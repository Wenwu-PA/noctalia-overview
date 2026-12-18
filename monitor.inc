// A generation identifies the Mac session that armed a delayed removal.
QString sessionPath = base + "/overview-mac";
QString modePath = base + "/overview-mode";
QString readText(const QString &path) {
  QFile file(path);
  return file.open(QFile::ReadOnly)
             ? QString::fromUtf8(file.readAll()).trimmed()
             : QString();
}
void writeText(const QString &path, QString value) {
  QSaveFile file(path);
  auto bytes = value.toUtf8();
  if (!file.open(QFile::WriteOnly) || file.write(bytes) != bytes.size() ||
      !file.commit())
    throw QString("Не удалось сохранить состояние экрана");
}
QString monitorMode() {
  auto value = readText(modePath);
  return value.isEmpty() ? "auto" : value;
}
void hyprctl(const QStringList &args) {
  QProcess process;
  process.start("hyprctl", args);
  if (!process.waitForFinished(4000) || process.exitCode() != 0 ||
      process.exitStatus() != QProcess::NormalExit)
    throw QString("Ошибка hyprctl: ") +
        QString::fromUtf8(process.readAllStandardError());
}
void setMacDisplay(bool enable) {
  if (screenName != "HEADLESS-MAC")
    throw QString("Для управления нужен HEADLESS-MAC");
  Desktop desk;
  if (desk.remoteId >= 0) {
    for (QJsonValue monitor : desk.monitors)
      if (monitor["name"] == screenName &&
          monitor["hardwareDetails"].toObject()["backend"] != "headless")
        throw QString("Выход не является виртуальным");
  }
  if (!enable) {
    if (desk.remoteId < 0)
      return;
    if (desk.monitors.size() < 2)
      throw QString("Нет другого экрана");
    transfer("remoteRestore");
    // Windows opened on the Mac have no previous physical workspace.
    transfer("evacuate");
    hyprctl({"output", "remove", screenName});
    if (Desktop().remoteId >= 0)
      throw QString("Экран остался включён");
    return;
  }
  if (desk.remoteId < 0)
    hyprctl({"output", "create", "headless", screenName});
  hyprctl(
      {"eval",
       R"(hl.monitor({output="HEADLESS-MAC",mode="2560x1664@60",position="3640x0",scale=1,disabled=false}))"});
  for (int attempt = 0; attempt < 30; ++attempt) {
    for (QJsonValue m : query("monitors"))
      if (m["name"] == screenName && m["width"] == 2560 &&
          m["height"] == 1664 &&
          m["activeWorkspace"].toObject()["id"].toInt() > 0)
        return;
    QThread::msleep(100);
  }
  throw QString("HEADLESS-MAC не готов");
}
void macCommand(QString action, QString token = {}) {
  QLockFile lock(sessionPath + ".lock");
  if (!lock.tryLock(5000))
    throw QString("Экран занят");
  if (action == "on" || action == "off" || action == "auto") {
    if (action != "auto")
      setMacDisplay(action == "on");
    writeText(modePath, action);
    return;
  }
  if (action == "start") {
    if (monitorMode() == "off")
      return;
    setMacDisplay(true);
    writeText(sessionPath, QUuid::createUuid().toString());
    if (!QProcess::startDetached(QCoreApplication::applicationFilePath(),
                                 {"--watch"}))
      throw QString("Не удалось запустить наблюдение");
  } else if (action == "end") {
    auto current = readText(sessionPath);
    if (!current.isEmpty() &&
        !QProcess::startDetached(QCoreApplication::applicationFilePath(),
                                 {"--expire", current}))
      throw QString("Не удалось запланировать отключение");
  } else if (action == "expire" && !token.isEmpty() &&
             readText(sessionPath) == token) {
    if (monitorMode() == "auto")
      setMacDisplay(false);
    QFile::remove(sessionPath);
  }
}
