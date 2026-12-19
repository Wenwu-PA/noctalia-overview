#ifdef OVERVIEW_UI_TEST
#include <QTest>
#endif
#include "export.h"
#include "foreign.h"
#include <LayerShellQt/Window>
#include <QGuiApplication>
#include <QIcon>
#include <QImageReader>
#include <QLocalSocket>
#include <QPainter>
#include <QPainterPath>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQuickImageProvider>
#include <QQuickItem>
#include <QQuickView>
#include <QSGImageNode>
#include <QScreen>
#include <QtCore>
#include <QtGui/qguiapplication_platform.h>
#include <memory>
#include <sys/mman.h>
#include <unistd.h>
#include <wayland-client.h>
using Export = hyprland_toplevel_export_manager_v1;
using Frame = hyprland_toplevel_export_frame_v1;
static Export *exporter = nullptr;
static wl_shm *shm = nullptr;
#include "capture.inc"

void initCapture() {
  auto *display =
      qGuiApp->nativeInterface<QNativeInterface::QWaylandApplication>()
          ->display();
  auto registry = wl_display_get_registry(display);
  static const wl_registry_listener listener = {
      [](void *, wl_registry *r, uint32_t id, const char *type,
         uint32_t version) {
        if (!strcmp(type, "wl_shm"))
          shm = (wl_shm *)wl_registry_bind(r, id, &wl_shm_interface, 1);
        if (!strcmp(type, "hyprland_toplevel_export_manager_v1") &&
            version >= 2)
          exporter = (Export *)wl_registry_bind(
              r, id, &hyprland_toplevel_export_manager_v1_interface, 2);
      },
      [](void *, wl_registry *, uint32_t) {}};
  wl_registry_add_listener(registry, &listener, nullptr);
  wl_display_roundtrip(display);
  wl_registry_destroy(registry);
}

QString base = qEnvironmentVariable("XDG_RUNTIME_DIR") + "/hypr/" +
               qEnvironmentVariable("HYPRLAND_INSTANCE_SIGNATURE");
QString screenName = qEnvironmentVariable("OVERVIEW_OUTPUT", "HEADLESS-MAC");
QString journal = base + "/overview.json";
QByteArray socketCommand(QString command) {
  QLocalSocket socket;
  socket.connectToServer(base + "/.socket.sock");
  if (!socket.waitForConnected(700))
    throw QString("Нет соединения с Hyprland");
  socket.write(command.toUtf8());
  if (!socket.waitForReadyRead(1200))
    throw QString("Hyprland не ответил");
  QByteArray data = socket.readAll();
  while (socket.state() == QLocalSocket::ConnectedState) {
    if (!socket.waitForReadyRead(700) &&
        socket.state() == QLocalSocket::ConnectedState)
      throw QString("Ошибка чтения IPC");
    data += socket.readAll();
  }
  return data.trimmed();
}
auto ipc = socketCommand;
QJsonArray query(QString name) {
  auto doc = QJsonDocument::fromJson(ipc("j/" + name));
  if (!doc.isArray())
    throw QString("Ошибка IPC ") + name;
  return doc.array();
}
void dispatch(QString expr) {
  auto result = ipc("/dispatch " + expr);
  if (result != "ok")
    throw QString::fromUtf8(result);
}
QJsonObject load(QString path) {
  QFile file(path);
  if (!file.open(QFile::ReadOnly))
    return {};
  return QJsonDocument::fromJson(file.readAll()).object();
}
QString workspace(QJsonObject ws) {
  int id = ws["id"].toInt();
  if (id > 0)
    return QString::number(id);
  auto n = ws["name"].toString();
  return n.startsWith("special:") ? n : "name:" + n;
}
QString quote(QString value) {
  if (value.contains(QRegularExpression("[\\x00-\\x1f]")))
    throw QString("Недопустимое имя");
  return "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"") + "\"";
}
struct Desktop {
  QJsonArray monitors = query("monitors"), clients = query("clients");
  QString output;
  int remoteId = -1;
  QMap<int, QString> names;
  QJsonObject active;
  QJsonArray windows() const {
    QJsonArray result;
    for (auto item : clients) {
      auto c = item.toObject();
      if (!c["mapped"].toBool())
        continue;
      c["ws"] = workspace(c["workspace"].toObject());
      c["monitorName"] = names.value(c["monitor"].toInt());
      result.append(c);
    }
    return result;
  }
  Desktop() {
    for (QJsonValue m : monitors) {
      auto name = m["name"].toString();
      int id = m["id"].toInt();
      names[id] = name;
      if (m["activeWorkspace"].toObject()["id"].toInt() != 0)
        active[name] = workspace(m["activeWorkspace"].toObject());
      if (m["focused"].toBool())
        output = name;
      if (name == screenName) {
        remoteId = id;
      }
    }
  }
};
void save(const QJsonObject &data) {
  QSaveFile file(journal);
  auto bytes = QJsonDocument(data).toJson();
  if (!file.open(QFile::WriteOnly) || file.write(bytes) != bytes.size() ||
      !file.commit())
    throw QString("Ошибка записи журнала");
}
void transfer(QString action, QString address = {}, QString destination = {},
              int pid = 0) {
  QLockFile lock(journal + ".lock");
  if (!lock.tryLock(500))
    throw QString("Перенос уже выполняется");
  Desktop desk;
  if ((action == "pick" || action == "group" || action == "monitor") &&
      address.isEmpty())
    throw QString("Окно больше недоступно");
  QString group;
  if (!address.isEmpty()) {
    for (QJsonValue c : desk.clients) {
      if (!c["mapped"].toBool() || c["address"] != address ||
          c["pid"].toInt() != pid)
        continue;
      group = workspace(c["workspace"].toObject());
      // Focusing a window on this output reveals its own workspace.
      // No target workspace or move journal is needed for this operation.
      if (action == "pick" && !destination.isEmpty() &&
          desk.names.value(c["monitor"].toInt(-1)) == destination) {
        dispatch("hl.dsp.focus({ window = " + quote("address:" + address) +
                 " })");
        return;
      }
      break;
    }
    if (group.isEmpty())
      throw QString("Окно уже закрыто");
  }
  QString targetMonitor;
  if (action == "drop") {
    for (QJsonValue w : query("workspaces"))
      if (workspace(w.toObject()) == destination)
        targetMonitor = w["monitor"].toString();
    if (targetMonitor.isEmpty() || !desk.names.values().contains(targetMonitor))
      throw QString("Рабочий стол больше недоступен");
  }
  if (action == "evacuate") {
    if (desk.remoteId < 0)
      return;
    for (QJsonValue m : desk.monitors) {
      auto name = m["name"].toString();
      if (name == screenName || !desk.active.contains(name) ||
          m["hardwareDetails"].toObject()["backend"] == "headless")
        continue;
      if (targetMonitor.isEmpty() || name == "DP-1")
        targetMonitor = name;
    }
    destination = desk.active.value(targetMonitor).toString();
  }
  if (action == "monitor" || action == "all" || action == "pick" ||
      action == "group") {
    targetMonitor = destination;
    destination = desk.active.value(targetMonitor).toString();
    if (destination.isEmpty()) {
      if (!desk.names.values().contains(targetMonitor))
        throw QString("Экран %1 отключён").arg(targetMonitor);
      throw QString("На экране %1 нет активного рабочего стола").arg(targetMonitor);
    }
    if (action == "monitor")
      action = "drop";
  }
  bool restore = action == "restore" || action == "remoteRestore";
  if (action == "disconnect") {
    if (desk.remoteId >= 0)
      return;
    restore = true;
  }
  auto records = load(journal);
  for (auto item : desk.clients) {
    auto c = item.toObject();
    auto key = c["address"].toString();
    auto origin = workspace(c["workspace"].toObject());
    if (!c["mapped"].toBool())
      continue;
    if (action == "evacuate") {
      if (c["monitor"].toInt() != desk.remoteId ||
          origin.startsWith("special:"))
        continue;
      if (destination.isEmpty())
        throw QString("Нет физического экрана для возврата окон");
    }
    if (action == "group") {
      if (origin != group)
        continue;
    } else if (!address.isEmpty() && key != address)
      continue;
    auto selector = "window = " + quote("address:" + key);
    auto dest = destination;
    auto entry = records[key].toObject();
    bool same =
        entry["pid"] == c["pid"] && entry["initialClass"] == c["initialClass"];
    if (restore) {
      if (action != "restore" && !entry["remote"].toBool(true))
        continue;
      if (action == "remoteRestore" && c["monitor"].toInt() != desk.remoteId)
        continue;
      if (!same || !desk.names.values().contains(entry["monitor"].toString())) {
        if (!address.isEmpty())
          throw QString("Исходный стол окна недоступен");
        continue;
      }
      dest = entry["home"].toString();
    }
    if (dest.isEmpty())
      throw QString("Целевой экран недоступен");
    const bool toMac = targetMonitor == screenName;
    if (origin != dest) {
      if (!restore && action != "evacuate") {
        if (!same) {
          records[key] =
              QJsonObject{{"pid", c["pid"]},
                          {"initialClass", c["initialClass"]},
                          {"home", origin},
                          {"monitor", desk.names.value(c["monitor"].toInt())}};
        }
        auto record = records[key].toObject();
        record["remote"] = toMac;
        records[key] = record;
        save(records);
      }
      dispatch("hl.dsp.window.move({ workspace = " + quote(dest) +
               ", follow = false, " + selector + " })");
      bool verified = false;
      for (QJsonValue moved : query("clients"))
        if (moved["address"] == key && moved["pid"] == c["pid"] &&
            (targetMonitor.isEmpty() ||
             desk.names.value(moved["monitor"].toInt()) == targetMonitor) &&
            workspace(moved["workspace"].toObject()) == dest)
          verified = true;
      if (!verified)
        throw QString("Перемещение не подтверждено");
    }
    if (restore ||
        (action == "drop" && same && dest == entry["home"].toString())) {
      records.remove(key);
      save(records);
    }
    if (action == "pick")
      dispatch("hl.dsp.focus({ " + selector + " })");
  }
}
#include "monitor.inc"
// Blur the static wallpaper once on the image loader thread. Work at 1/8
// resolution so neither animation nor pointer movement needs a blur pass.
class Wallpaper : public QQuickImageProvider {
  QString path;
  QMutex mutex;

public:
  Wallpaper() : QQuickImageProvider(Image) {}
  void setPath(const QString &file) {
    QMutexLocker lock(&mutex);
    path = file;
  }
  QImage requestImage(const QString &id, QSize *size,
                      const QSize &requested) override {
    QMutexLocker lock(&mutex);
    QImageReader reader(path);
    lock.unlock();
    auto target = reader.size();
    if (target.isEmpty())
      return {};
    target.scale(requested / 8, Qt::KeepAspectRatioByExpanding);
    target = target.expandedTo(QSize(16, 16));
    reader.setScaledSize(target);
    auto image = reader.read();
    if (image.isNull())
      return {};
    // Repeated low-pass filtering softens edges without sampling the desktop.
    for (int divisor : {5, 4, 3, 2}) {
      image =
          image
              .scaled(target / divisor, Qt::IgnoreAspectRatio,
                      Qt::SmoothTransformation)
              .scaled(target, Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
    }
    QImage panel(requested, QImage::Format_ARGB32_Premultiplied);
    panel.fill(Qt::transparent);
    QPainter painter(&panel);
    painter.setRenderHints(QPainter::Antialiasing |
                           QPainter::SmoothPixmapTransform);
    const qreal radius = id.section('/', -1).toDouble();
    QBrush brush(image);
    const qreal scale = qMax(qreal(panel.width()) / image.width(),
                             qreal(panel.height()) / image.height());
    QTransform transform;
    transform.translate((panel.width() - image.width() * scale) / 2,
                        (panel.height() - image.height() * scale) / 2);
    brush.setTransform(transform.scale(scale, scale));
    painter.setBrush(brush);
    painter.setPen(Qt::NoPen);
    painter.drawRoundedRect(panel.rect(), radius, radius);
    painter.end();
    *size = panel.size();
    return panel;
  }
};

class AppIcons : public QQuickImageProvider {
public:
  AppIcons() : QQuickImageProvider(Pixmap) {}
  QPixmap requestPixmap(const QString &id, QSize *size,
                        const QSize &) override {
    auto icon = QIcon::fromTheme(
        id, QIcon::fromTheme(id.toLower(),
                             QIcon::fromTheme("application-x-executable")));
    auto pixmap = icon.pixmap(96, 96);
    *size = pixmap.size();
    return pixmap;
  }
};

class Controller : public QObject {
  Q_OBJECT
  const QString overviewOutput;

public:
  explicit Controller(const QString &output) : overviewOutput(output) {}
  Q_SIGNAL void desktopChanged();
  void listen() {
    auto socket = new QLocalSocket(this);
    auto refresh = new QTimer(this);
    refresh->setSingleShot(true);
    connect(refresh, &QTimer::timeout, this, &Controller::desktopChanged);
    connect(socket, &QLocalSocket::readyRead, this, [socket, refresh] {
      while (socket->canReadLine()) {
        auto event = socket->readLine().split('>').first();
        if (event == "openwindow" || event == "closewindow" ||
            event == "movewindow" || event == "workspace" ||
            event == "moveworkspace" || event == "monitoradded" ||
            event == "monitorremoved" || event == "createworkspace" ||
            event == "destroyworkspace")
          refresh->start(110);
      }
    });
    socket->connectToServer(base + "/.socket2.sock");
  }
  Q_SIGNAL void batchFinished(QString error, QVariantMap state);
  Q_INVOKABLE void batch(QString action, QString target, QString address,
                         int pid) {
    auto worker = QThread::create([this, action, target, address, pid] {
      const auto error = act(action, address, target, pid);
      emit batchFinished(error, snapshot());
    });
    connect(worker, &QThread::finished, worker, &QObject::deleteLater);
    connect(QCoreApplication::instance(), &QCoreApplication::aboutToQuit,
            worker, [worker] { worker->wait(); });
    worker->start();
  }
  Q_INVOKABLE QVariantMap snapshot() {
    try {
      Desktop d;
      return {{"cards", d.windows().toVariantList()},
              {"active", d.active.toVariantMap()}};
    } catch (QString error) {
      return {{"error", error}};
    }
  }
  Q_INVOKABLE QString act(QString action, QString addr, QString dest, int pid) {
    try {
      transfer(action, addr, action == "pick" ? overviewOutput : dest, pid);
      return {};
    } catch (QString error) {
      return error.isEmpty() ? "Ошибка Hyprland" : error;
    }
  }
};
int watch() {
  QLockFile lock(journal + ".watch");
  if (!lock.tryLock())
    return 0;
  QLocalSocket events;
  events.connectToServer(base + "/.socket2.sock");
  if (!events.waitForConnected())
    return 1;
  QTimer retry;
  retry.setSingleShot(true);
  auto recover = [&] {
    try {
      transfer("disconnect");
    } catch (QString err) {
      qWarning() << err;
      retry.start(3000);
    }
  };
  QObject::connect(&retry, &QTimer::timeout, recover);
  QObject::connect(&events, &QLocalSocket::readyRead, [&] {
    while (events.canReadLine()) {
      auto line = events.readLine().trimmed();
      if (line.startsWith("monitorremoved>>") ||
          line.startsWith("monitoradded>>"))
        retry.start(400);
    }
  });
  QObject::connect(&events, &QLocalSocket::disconnected,
                   QCoreApplication::instance(), &QCoreApplication::quit);
  // A paused Desktop does not necessarily execute Sunshine's undo command.
  const QString logPath =
      QDir::homePath() +
      "/.var/app/dev.lizardbyte.app.Sunshine/config/sunshine/sunshine.log";
  QFileSystemWatcher logs;
  logs.addPath(QFileInfo(logPath).absolutePath());
  logs.addPath(logPath);
  qint64 offset = QFileInfo(logPath).size();
  QObject::connect(&logs, &QFileSystemWatcher::directoryChanged, [&] {
    if (!logs.files().contains(logPath) && logs.addPath(logPath))
      offset = 0;
  });
  QObject::connect(&logs, &QFileSystemWatcher::fileChanged, [&] {
    QFile log(logPath);
    if (!log.open(QFile::ReadOnly))
      return;
    if (log.size() < offset)
      offset = 0;
    log.seek(offset);
    while (!log.atEnd()) {
      auto raw = log.readLine();
      if (!raw.endsWith('\n'))
        break;
      auto line = raw.trimmed();
      offset = log.pos();
      if (readText(sessionPath).isEmpty())
        continue;
      try {
        if (line.endsWith("Info: CLIENT DISCONNECTED"))
          macCommand("end");
        if (line.endsWith("Info: CLIENT CONNECTED")) {
          QLockFile guard(sessionPath + ".lock");
          if (guard.tryLock(1000) && !readText(sessionPath).isEmpty())
            writeText(sessionPath, QUuid::createUuid().toString());
        }
      } catch (QString error) {
        qWarning() << error;
      }
    }
  });
  recover();
  return QCoreApplication::exec();
}
#include "test.inc"
int main(int argc, char **argv) {
  try {
    const QString option = argc > 1 ? QString(argv[1]) : QString();
    const bool demo = option == "--demo" || option == "--canvas-demo";
    if (argc > 1 && option != "--canvas" && !demo) {
      QCoreApplication app(argc, argv);
      QString mode = argv[1];
      if (mode == "--phone-start") {
        macCommand("phone");
        return 0;
      }
      if (mode == "--mac-start" || mode == "--mac-end") {
        macCommand(mode.mid(6));
        return 0;
      }
      if (mode == "--expire" && argc == 3) {
        QThread::sleep(30);
        macCommand("expire", argv[2]);
        return 0;
      }
      if (mode == "--test")
        return selfTest();
      if (mode == "--watch")
        return watch();
      if (mode == "--restore") {
        transfer("restore");
        return 0;
      }
      if (mode == "--check") {
        Desktop d;
        qInfo() << "overview" << d.output
                << "windows" << d.clients.size();
        return 0;
      }
      fprintf(stderr, "Usage: noctalia-overview [--demo|--check|--test|--restore|--mac-start|--mac-end]\n");
      return mode == "--help" ? 0 : 2;
    }
#ifdef OVERVIEW_UI_TEST
    if (!demo)
      return 2;
    QTemporaryDir testConfig;
    if (!testConfig.isValid() ||
        !QDir(testConfig.path()).mkdir("material-widgets-companion"))
      return 1;
    qputenv("XDG_CONFIG_HOME", testConfig.path().toUtf8());
    qputenv("XDG_STATE_HOME", testConfig.path().toUtf8());
    QDir(testConfig.path()).mkdir("noctalia");
#endif
    QGuiApplication app(argc, argv);
    if (QIcon::themeName().isEmpty())
      QIcon::setThemeName("breeze");
    QCoreApplication::addLibraryPath(app.applicationDirPath() +
                                     "/lib/qt6/plugins");
    QJsonArray cards;
    QJsonObject active;
    QString output;
    std::unique_ptr<QLockFile> viewLock;
    bool fullscreen = false;
    if (demo) {
      output = "DP-1";
      active = {{"HDMI-A-1", "8"}, {"DP-1", "2"}, {"DP-2", "11"}};
      const QStringList apps{"firefox", "org.kde.dolphin", "kitty",  "code",
                             "steam",   "telegram",        "discord"};
      for (int i = 1; i <= 11; i++) {
        cards.append(QJsonObject{{"title", "Window " + QString::number(i)},
                                 {"class", apps[(i - 1) % apps.size()]},
                                 {"monitorName", i < 8    ? "DP-1"
                                                 : i < 11 ? "HDMI-A-1"
                                                          : "DP-2"},
                                 {"ws", QString::number(i)},
                                 {"pid", i},
                                 {"address", "0x0"}});
      }
    } else {
      Desktop d;
      output = d.output;
      viewLock = std::make_unique<QLockFile>(
          journal + ".view-" + QUrl::toPercentEncoding(output));
      viewLock->setStaleLockTime(0);
      if (!viewLock->tryLock()) {
        if (viewLock->error() == QLockFile::LockFailedError)
          return 0;
        throw QString("Не удалось создать блокировку обзора");
      }
      for (QJsonValue monitor : d.monitors)
        if (monitor["name"] == output)
          fullscreen = !monitor["solitary"].toString().isEmpty() &&
                       monitor["solitary"].toString() != "0";
      for (QJsonValue client : d.clients)
        if (d.names.value(client["monitor"].toInt()) == output &&
            workspace(client["workspace"].toObject()) ==
                d.active.value(output).toString() &&
            client["fullscreen"].toInt() >= 2)
          fullscreen = true;
      cards = d.windows();
      active = d.active;
      initCapture();
    }
    qmlRegisterType<ScreencopyView>("Native", 1, 0, "Preview");
    Controller controller(output);
    QQuickView view;
    view.engine()->addImageProvider("apps", new AppIcons);
    QObject::connect(view.engine(), &QQmlEngine::quit, &app,
                     &QCoreApplication::quit);
    if (!demo) {
      QScreen *screen = nullptr;
      for (auto s : app.screens())
        if (s->name() == output)
          screen = s;
      if (!screen)
        throw QString("Экран не найден ") + output;
      view.setScreen(screen);
      view.resize(screen->size());
      using Layer = LayerShellQt::Window;
      auto layer = Layer::get(&view);
      layer->setScreen(screen);
      layer->setScope("noctalia-overview");
      // Film Grain owns a click-through overlay. Top keeps it above our
      // surface. A fullscreen client can cover the top layer, so use overlay
      // there.
      layer->setLayer(fullscreen ? Layer::LayerOverlay : Layer::LayerTop);
      layer->setExclusiveZone(-1);
      layer->setAnchors(Layer::Anchors(Layer::AnchorLeft) | Layer::AnchorRight |
                        Layer::AnchorTop | Layer::AnchorBottom);
      layer->setKeyboardInteractivity(Layer::KeyboardInteractivityExclusive);
      QObject::connect(&app, &QGuiApplication::screenRemoved, [&](QScreen *s) {
        if (s->name() == output)
          app.quit();
      });
    } else
      view.resize(2560, 1664);
    auto ctx = view.rootContext();
    const auto stateDir = qEnvironmentVariable(
        "XDG_STATE_HOME", QDir::homePath() + "/.local/state") + "/noctalia";
    const auto settingsPath = stateDir + "/settings.toml";
    auto background = new Wallpaper;
    view.engine()->addImageProvider("wallpaper", background);
    ctx->setContextProperty("wallpaperUrl", QString());
    QFileSystemWatcher wallpaperWatcher;
    QTimer wallpaperTimer;
    wallpaperTimer.setSingleShot(true);
    wallpaperTimer.setInterval(100);
    QString wallpaper;
    int revision = 0;
    bool imageChanged = false;
    auto readWallpaper = [&] {
      if (!wallpaperWatcher.directories().contains(stateDir))
        wallpaperWatcher.addPath(stateDir);
      QFile settings(settingsPath);
      if (!settings.open(QFile::ReadOnly))
        return;
      if (!wallpaperWatcher.files().contains(settingsPath))
        wallpaperWatcher.addPath(settingsPath);
      QString next;
      while (!settings.atEnd()) {
        auto line = QString::fromUtf8(settings.readLine());
        if (!line.startsWith("wallpaper ="))
          continue;
        QRegularExpression paths(
            R"rx("?([\w.-]+)"?\s*=\s*\{\s*path\s*=\s*"([^"]+)")rx");
        auto matches = paths.globalMatch(line);
        while (matches.hasNext()) {
          auto match = matches.next();
          const auto name = match.captured(1);
          if ((name == "default" || name == output) &&
              QFileInfo::exists(match.captured(2))) {
            next = match.captured(2);
            if (name == output)
              break;
          }
        }
        break;
      }
      if (next.isEmpty() || (next == wallpaper && !imageChanged))
        return;
      if (wallpaperWatcher.files().contains(wallpaper))
        wallpaperWatcher.removePath(wallpaper);
      wallpaper = next;
      imageChanged = false;
      wallpaperWatcher.addPath(wallpaper);
      background->setPath(wallpaper);
      ctx->setContextProperty("wallpaperUrl",
                              QString("image://wallpaper/%1").arg(++revision));
    };
    QObject::connect(&wallpaperTimer, &QTimer::timeout, &view, readWallpaper);
    QObject::connect(&wallpaperWatcher, &QFileSystemWatcher::fileChanged,
                     &view, [&](const QString &file) {
                       imageChanged |= file == wallpaper;
                       wallpaperTimer.start();
                     });
    QObject::connect(&wallpaperWatcher, &QFileSystemWatcher::directoryChanged,
                     &view, [&] { wallpaperTimer.start(); });
    readWallpaper();
    ctx->setContextProperty("backend", &controller);
    ctx->setContextProperty("demo", demo);
    ctx->setContextProperty("currentOutput", output);
    if (!demo)
      controller.listen();
    ctx->setContextProperty("initialCards", cards.toVariantList());
    ctx->setContextProperty("initialActive", active.toVariantMap());
    const auto paletteDir =
        QStandardPaths::writableLocation(QStandardPaths::ConfigLocation) +
        "/material-widgets-companion";
    const auto paletteFile = paletteDir + "/noctalia-palette.json";
    QFileSystemWatcher paletteWatcher;
    QTimer paletteTimer;
    paletteTimer.setSingleShot(true);
    paletteTimer.setInterval(45);
    QVariantMap palette;
    auto readPalette = [&] {
      if (!paletteWatcher.directories().contains(paletteDir))
        paletteWatcher.addPath(paletteDir);
      if (!paletteWatcher.files().contains(paletteFile))
        paletteWatcher.addPath(paletteFile);
      auto next = load(paletteFile).toVariantMap();
      for (auto it = next.begin(); it != next.end();) {
        if (!QColor::isValidColorName(it.value().toString()))
          it = next.erase(it);
        else
          ++it;
      }
      if (next.isEmpty() || next == palette)
        return;
      palette = next;
      ctx->setContextProperty("theme", palette);
    };
    ctx->setContextProperty("theme", palette);
    readPalette();
    QObject::connect(&paletteTimer, &QTimer::timeout, &view, readPalette);
    auto schedulePalette = [&] { paletteTimer.start(); };
    QObject::connect(&paletteWatcher, &QFileSystemWatcher::fileChanged,
                     &view, schedulePalette);
    QObject::connect(&paletteWatcher, &QFileSystemWatcher::directoryChanged,
                     &view, schedulePalette);
    view.setColor(Qt::transparent);
    view.setResizeMode(QQuickView::SizeRootObjectToView);
    view.setSource(QUrl("qrc:/Overview.qml"));
    if (view.status() != QQuickView::Ready)
      return 1;
    view.show();
#ifdef OVERVIEW_UI_TEST
#include "gestures.inc"
#else
    if (demo)
      QTimer::singleShot(650, [&] {
        app.exit(view.grabWindow().save(option == "--canvas-demo" ? "build/canvas.png"
                                               : "build/demo.png")
                     ? 0
                     : 1);
      });
#endif
    return app.exec();
  } catch (QString e) {
    fprintf(stderr, "%s\n", qPrintable(e));
    return 1;
  }
}
#include "main.moc"
