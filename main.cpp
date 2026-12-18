#include "export.h"
#include "foreign.h"
#include <LayerShellQt/Window>
#include <QGuiApplication>
#include <QIcon>
#include <QImageReader>
#include <QLocalSocket>
#include <QPainter>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQuickImageProvider>
#include <QQuickItem>
#include <QQuickView>
#include <QSGImageNode>
#include <QScreen>
#include <QtCore>
#include <QtGui/qguiapplication_platform.h>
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
  QString target, output;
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
        target = active.value(name).toString();
      }
    }
    if (remoteId >= 0)
      output = screenName;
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
  if (action == "remotePick" || action == "group") {
    if (desk.target.isEmpty())
      throw QString("Экран MacBook отключён");
    if (action == "remotePick")
      action = "pick";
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
  if (action == "monitor" || action == "all") {
    targetMonitor = destination;
    destination = desk.active.value(targetMonitor).toString();
    if (destination.isEmpty() || (action == "monitor" && address.isEmpty()))
      throw QString("Экран отключён или рабочий стол недоступен");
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
  QString group;
  for (QJsonValue c : desk.clients)
    if (c["mapped"].toBool() && c["address"] == address &&
        c["pid"].toInt() == pid)
      group = workspace(c["workspace"].toObject());
  if (!address.isEmpty() && group.isEmpty())
    throw QString("Окно уже закрыто");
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
    auto dest = destination.isEmpty() ? desk.target : destination;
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
    } else if (action == "pick" && desk.remoteId < 0)
      dest = origin;
    if (dest.isEmpty())
      throw QString("Виртуальный экран недоступен");
    const bool toMac = desk.remoteId >= 0 &&
                       (targetMonitor.isEmpty() ? dest == desk.target
                                                : targetMonitor == screenName);
    if (origin != dest) {
      if (!restore && (action == "all" || action == "drop" || toMac)) {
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

public:
  explicit Wallpaper(QString file)
      : QQuickImageProvider(Image), path(std::move(file)) {}
  QImage requestImage(const QString &id, QSize *size,
                      const QSize &requested) override {
    QImageReader reader(path);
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

QVariantList workspaceList() {
  QMap<int, QString> ordered;
  for (QJsonValue w : query("workspaces"))
    ordered[w["id"].toInt()] = workspace(w.toObject());
  QVariantList result;
  for (const auto &name : ordered)
    result.append(name);
  return result;
}

class Controller : public QObject {
  Q_OBJECT
public:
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
              {"active", d.active.toVariantMap()},
              {"spaces", workspaceList()},
              {"mode", monitorMode()}};
    } catch (QString error) {
      return {{"error", error}};
    }
  }
  Q_INVOKABLE QString act(QString action, QString addr, QString dest, int pid) {
    try {
      if (action == "display")
        macCommand(dest);
      else
        transfer(action, addr, dest, pid);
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
    const bool canvas = option == "--canvas" || option == "--canvas-demo";
    const bool demo = option == "--demo" || option == "--canvas-demo";
    if (argc > 1 && !canvas && !demo) {
      QCoreApplication app(argc, argv);
      QString mode = argv[1];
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
        qInfo() << d.output << d.target << d.clients.size();
        return 0;
      }
      return 2;
    }
    QGuiApplication app(argc, argv);
    if (QIcon::themeName().isEmpty())
      QIcon::setThemeName("breeze");
    QCoreApplication::addLibraryPath(app.applicationDirPath() +
                                     "/lib/qt6/plugins");
    QJsonArray cards, spaces;
    QJsonObject active;
    QString output;
    bool remote = true;
    bool fullscreen = false;
    if (demo) {
      active = {{"HDMI-A-1", "8"}, {"DP-1", "2"}, {"HEADLESS-MAC", "11"}};
      const QStringList apps{"firefox", "org.kde.dolphin", "kitty",  "code",
                             "steam",   "telegram",        "discord"};
      for (int i = 1; i <= 11; i++) {
        spaces.append(QString::number(i));
        cards.append(QJsonObject{{"title", "Window " + QString::number(i)},
                                 {"class", apps[(i - 1) % apps.size()]},
                                 {"monitorName", i < 8    ? "DP-1"
                                                 : i < 11 ? "HDMI-A-1"
                                                          : "HEADLESS-MAC"},
                                 {"ws", QString::number(i)},
                                 {"pid", i},
                                 {"address", "0x0"}});
      }
    } else {
      Desktop d;
      output = d.output;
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
      remote = d.remoteId >= 0;
      if (remote &&
          !QProcess::startDetached(app.applicationFilePath(), {"--watch"}))
        return 1;
      cards = d.windows();
      active = d.active;
      spaces = QJsonArray::fromVariantList(workspaceList());
      initCapture();
    }
    qmlRegisterType<ScreencopyView>("Native", 1, 0, "Preview");
    Controller controller;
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
    QFile settings(qEnvironmentVariable("XDG_STATE_HOME",
                                        QDir::homePath() + "/.local/state") +
                   "/noctalia/settings.toml");
    // Noctalia stores the default and output overrides in an inline TOML table.
    QString wallpaper;
    if (settings.open(QFile::ReadOnly)) {
      while (!settings.atEnd()) {
        auto line = QString::fromUtf8(settings.readLine());
        if (!line.startsWith("wallpaper ="))
          continue;
        QRegularExpression paths(
            R"rx(([\w-]+)\s*=\s*\{\s*path\s*=\s*"([^"]+)")rx");
        auto matches = paths.globalMatch(line);
        while (matches.hasNext()) {
          auto match = matches.next();
          if (match.captured(1) == "default" || match.captured(1) == output) {
            if (QFileInfo::exists(match.captured(2)))
              wallpaper = match.captured(2);
            if (match.captured(1) == output)
              break;
          }
        }
      }
    }
    view.engine()->addImageProvider("wallpaper", new Wallpaper(wallpaper));
    ctx->setContextProperty(
        "wallpaperUrl",
        wallpaper.isEmpty() ? QString() : QString("image://wallpaper/blur"));
    ctx->setContextProperty("backend", &controller);
    ctx->setContextProperty("demo", demo);
    ctx->setContextProperty("startCanvas", canvas);
    ctx->setContextProperty("remoteOutput", screenName);
    if (!demo)
      controller.listen();
    ctx->setContextProperty("displayMode", monitorMode());
    ctx->setContextProperty("initialCards", cards.toVariantList());
    ctx->setContextProperty("initialActive", active.toVariantMap());
    ctx->setContextProperty("initialSpaces", spaces.toVariantList());
    ctx->setContextProperty(
        "theme",
        load(QStandardPaths::writableLocation(QStandardPaths::ConfigLocation) +
             "/material-widgets-companion/noctalia-palette.json")
            .toVariantMap());
    view.setColor(Qt::transparent);
    view.setResizeMode(QQuickView::SizeRootObjectToView);
    view.setSource(
        QUrl::fromLocalFile(app.applicationDirPath() + "/Overview.qml"));
    if (view.status() != QQuickView::Ready)
      return 1;
    view.show();
    if (demo)
      QTimer::singleShot(650, [&] {
        app.exit(view.grabWindow().save(canvas ? "build/canvas.png"
                                               : "build/demo.png")
                     ? 0
                     : 1);
      });
    return app.exec();
  } catch (QString e) {
    fprintf(stderr, "%s\n", qPrintable(e));
    return 1;
  }
}
#include "main.moc"
