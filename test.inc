int selfTest() {
  QTemporaryDir directory;
  if (!directory.isValid())
    return 1;
  journal = directory.filePath("journal");
  static bool attached = true;
  static int current = 8;
  static int activeDesk = 8;
  static bool focusMac = false;
  static int focusCalls = 0;
  static int pid = 123;
  ipc = [](QString cmd) -> QByteArray {
    if (cmd == "j/monitors") {
      QJsonArray rows{QJsonObject{{"name", "HDMI-A-1"},
                                  {"id", 0},
                                  {"focused", !focusMac},
                                  {"activeWorkspace", QJsonObject{{"id", activeDesk}}}}};
      if (attached)
        rows.append(QJsonObject{{"name", screenName},
                                {"id", 2},
                                {"focused", focusMac},
                                {"activeWorkspace", QJsonObject{{"id", 11}}}});
      return QJsonDocument(rows).toJson();
    }
    if (cmd == "j/workspaces") {
      QJsonArray rows{QJsonObject{{"id", 8}, {"monitor", "HDMI-A-1"}}};
      if (attached)
        rows.append(QJsonObject{{"id", 11}, {"monitor", screenName}});
      return QJsonDocument(rows).toJson();
    }
    if (cmd == "j/clients") {
      QJsonObject client{{"address", "0xabc"},
                         {"pid", pid},
                         {"monitor", current == 11 ? 2 : 0},
                         {"mapped", true},
                         {"initialClass", "test"},
                         {"workspace", QJsonObject{{"id", current}}}};
      return QJsonDocument(QJsonArray{client}).toJson();
    }
    if (cmd.startsWith("/dispatch hl.dsp.window.move") &&
        cmd.contains("address:0xabc")) {
      if (cmd.contains("workspace = \"11\""))
        current = 11;
      else if (cmd.contains("workspace = \"8\""))
        current = 8;
      else
        return "bad workspace";
      return "ok";
    }
    if (cmd.startsWith("/dispatch hl.dsp.focus")) {
      ++focusCalls;
      return "ok";
    }
    return "bad command";
  };
  Controller controller("HDMI-A-1");
  current = 7;
  for (int active : {8, 0}) {
    activeDesk = active;
    const auto before = focusCalls;
    if (!controller.act("pick", "0xabc", {}, pid).isEmpty() ||
        current != 7 || focusCalls != before + 1 || QFile::exists(journal))
      return 25;
  }
  if (controller.act("pick", "0xabc", {}, pid + 1).isEmpty() ||
      focusCalls != 2)
    return 26;
  activeDesk = 8;
  focusCalls = 0;
  current = 11;
  if (Desktop().output != "HDMI-A-1")
    return 20;
  transfer("pick", "0xabc", Desktop().output, pid);
  if (current != 8 || focusCalls != 1)
    return 21;
  transfer("remoteRestore");
  if (current != 8)
    return 22;
  transfer("restore");
  if (current != 11)
    return 23;
  transfer("evacuate");
  if (current != 8 || !load(journal).isEmpty())
    return 17;
  attached = false;
  try {
    transfer("pick", "0xabc", screenName, pid);
    return 18;
  } catch (const QString &) {
  }
  try {
    transfer("drop", "0xabc", "11", pid);
    return 19;
  } catch (const QString &) {
  }
  attached = true;
  current = 11;
  transfer("all", {}, "HDMI-A-1");
  if (current != 8 || load(journal).isEmpty())
    return 13;
  transfer("remoteRestore");
  if (current != 8 || load(journal).isEmpty())
    return 16;
  transfer("restore");
  if (current != 11 || !load(journal).isEmpty())
    return 14;
  current = 8;
  transfer("all", {}, screenName);
  transfer("all", {}, "HDMI-A-1");
  transfer("restore");
  if (current != 8 || !load(journal).isEmpty())
    return 15;
  transfer("monitor", "0xabc", screenName, pid);
  if (current != 11 || load(journal).isEmpty())
    return 9;
  transfer("monitor", "0xabc", "HDMI-A-1", pid);
  if (current != 8 || !load(journal).isEmpty())
    return 10;
  try {
    transfer("monitor", "0xabc", "removed", pid);
    return 11;
  } catch (const QString &) {
    if (current != 8)
      return 12;
  }
  focusMac = true;
  transfer("pick", "0xabc", Desktop().output, pid);
  if (focusCalls != 2)
    return 24;
  focusMac = false;
  transfer("disconnect");
  if (current != 11 || load(journal).isEmpty())
    return 2;
  attached = false;
  transfer("disconnect");
  if (current != 8 || !load(journal).isEmpty())
    return 3;
  attached = true;
  transfer("drop", "0xabc", "11", pid);
  ++pid;
  transfer("restore");
  if (current != 11 || load(journal).isEmpty())
    return 4;
  --pid;
  transfer("restore");
  if (current != 8 || !load(journal).isEmpty())
    return 5;
  sessionPath = directory.filePath("session");
  modePath = directory.filePath("mode");
  writeText(sessionPath, "reconnected");
  macCommand("expire", "ending:stream");
  if (Desktop().output != "HDMI-A-1" || readText(sessionPath) != "reconnected")
    return 33;
  macCommand("expire", "old-session");
  if (readText(sessionPath) != "reconnected")
    return 6;
  writeText(modePath, "on");
  macCommand("expire", "reconnected");
  if (QFileInfo::exists(sessionPath))
    return 7;
  auto display = [](bool enabled) { attached = enabled; };
  macCommand("on", {}, display);
  macCommand("auto", {}, display);
  if (attached || monitorMode() != "auto")
    return 27;
  macCommand("on", {}, display);
  writeText(sessionPath, "stream");
  macCommand("auto", {}, display);
  if (!attached || readText(sessionPath) != "stream")
    return 28;
  macCommand("expire", "stream", display);
  if (attached || QFile::exists(sessionPath))
    return 29;
  macCommand("on", {}, display);
  writeText(sessionPath, "previous-mac");
  macCommand("phone", {}, display);
  if (!attached)
    return 31;
  macCommand("auto", {}, display);
  macCommand("phone", {}, display);
  if (attached || QFile::exists(sessionPath))
    return 32;
  writeText(sessionPath, "stale");
  macCommand("off", {}, display);
  if (QFile::exists(sessionPath))
    return 30;
  macCommand("start");
  return QFileInfo::exists(sessionPath) ? 8 : 0;
}
