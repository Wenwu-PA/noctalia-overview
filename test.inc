int selfTest() {
  QTemporaryDir directory;
  if (!directory.isValid())
    return 1;
  journal = directory.filePath("journal");
  static bool attached = true;
  static int current = 8;
  static int pid = 123;
  ipc = [](QString cmd) -> QByteArray {
    if (cmd == "j/monitors") {
      QJsonArray rows{QJsonObject{{"name", "HDMI-A-1"}, {"id", 0}}};
      if (attached)
        rows.append(QJsonObject{{"name", screenName},
                                {"id", 2},
                                {"activeWorkspace", QJsonObject{{"id", 11}}}});
      return QJsonDocument(rows).toJson();
    }
    if (cmd == "j/clients") {
      QJsonObject client{{"address", "0xabc"},
                         {"pid", pid},
                         {"monitor", current == 8 ? 0 : 2},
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
    if (cmd.startsWith("/dispatch hl.dsp.focus"))
      return "ok";
    return "bad command";
  };
  transfer("pick", "0xabc", "", pid);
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
  return current == 8 && load(journal).isEmpty() ? 0 : 5;
}
