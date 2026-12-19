QTimer::singleShot(400, [&] {
  auto root = view.rootObject();
  auto find = [&](auto &&self, QQuickItem *item,
                  const QString &name) -> QQuickItem * {
    if (item->objectName() == name)
      return item;
    for (auto child : item->childItems())
      if (auto found = self(self, child, name))
        return found;
    return nullptr;
  };
  auto point = [&](QString name) {
    auto item = find(find, root, name);
    if (!item)
      qFatal("missing %s", qPrintable(name));
    return item->mapToScene(item->boundingRect().center()).toPoint();
  };
  auto tile = find(find, root, "tile-0");
  auto world = find(find, root, "world");
  if (find(find, root, "location-0"))
    qFatal("unexpected preview header");
  if (find(find, root, "collect") || find(find, root, "restore") ||
      !find(find, root, "outline-0"))
    qFatal("unexpected canvas controls");
  for (const auto color : {"#123456", "#abcdef"}) {
    QSaveFile themeFile(paletteFile);
    if (!themeFile.open(QFile::WriteOnly))
      qFatal("palette test setup failed");
    themeFile.write(QJsonDocument(QJsonObject{{"primary", color}}).toJson());
    if (!themeFile.commit())
      qFatal("palette test write failed");
    QTest::qWait(160);
    if (root->property("accent").value<QColor>() != QColor(color))
      qFatal("live palette change failed");
  }
  for (const auto name : {"first.png", "next.png"}) {
    const auto path = testConfig.filePath(name);
    QImage sample(64, 64, QImage::Format_RGB32);
    sample.fill(Qt::blue);
    QSaveFile settings(settingsPath);
    if (!sample.save(path) || !settings.open(QFile::WriteOnly))
      qFatal("wallpaper test setup failed");
    settings.write(QString("wallpaper = { default = { path = \"%1\" } }\n")
                       .arg(path).toUtf8());
    if (!settings.commit())
      qFatal("wallpaper test write failed");
    QTest::qWait(250);
    if (wallpaper != path)
      qFatal("wallpaper update failed");
  }
  auto drag = [&](QPoint start) {
    QTest::mousePress(&view, Qt::LeftButton, Qt::NoModifier, start);
    for (int i = 1; i < 6; ++i)
      QTest::mouseMove(&view, start + QPoint(i * 15, i * 10), 20);
    QTest::mouseRelease(&view, Qt::LeftButton, Qt::NoModifier,
                        start + QPoint(75, 50));
    QTest::qWait(250);
  };
  auto before = world->x();
  drag({12, 12});
  if (world->x() == before)
    qFatal("pan failed");
  before = tile->x();
  drag(point("tile-0"));
  if (tile->x() == before)
    qFatal("drag failed");
  auto pos = point("tile-0");
  auto scale = world->scale();
  QWheelEvent wheel(pos, pos, {}, QPoint(0, 120), Qt::NoButton, Qt::NoModifier,
                    Qt::ScrollUpdate, false);
  QCoreApplication::sendEvent(&view, &wheel);
  QTest::qWait(350);
  if (world->scale() <= scale)
    qFatal("zoom failed");
  QTest::keyClick(&view, Qt::Key_0);
  QTest::qWait(350);
  auto click = [&](QString name) {
    QTest::mouseClick(&view, Qt::LeftButton, Qt::NoModifier, point(name));
    QTest::qWait(320);
  };
  auto sendToSecondOutput = [&](bool cancel) {
    auto origin = point("tile-0");
    auto target = point("monitor-DP-2");
    QTest::mousePress(&view, Qt::LeftButton, Qt::NoModifier, origin);
    QTest::mouseMove(&view, (origin + target) / 2, 30);
    QTest::qWait(50);
    auto feedback = find(find, root, "move-feedback");
    if (!root->property("moving").isValid() || !feedback || feedback->isVisible())
      qFatal("unexpected drag feedback");
    QTest::mouseMove(&view, target, 30);
    QTest::qWait(130);
    if (!root->property("destination").value<QObject *>())
      qFatal("no target");
    if (cancel)
      QTest::keyClick(&view, Qt::Key_Escape);
    QTest::mouseRelease(&view, Qt::LeftButton, Qt::NoModifier, target);
    QTest::qWait(200);
    if ((point("tile-0") - origin).manhattanLength() > 2)
      qFatal("position lost");
  };
  sendToSecondOutput(true);
  if (!root->property("notice").toString().isEmpty())
    qFatal("cancel failed");
  sendToSecondOutput(false);
  if (find(find, root, "move-feedback")->isVisible() ||
      tile->property("client").toMap().value("monitorName") != "DP-2")
    qFatal("move failed");
  click("monitor-DP-2");
  if (!tile->isVisible() || find(find, root, "tile-4")->isVisible())
    qFatal("filter failed");
  QTest::keyClick(&view, Qt::Key_Z, Qt::ControlModifier);
  QTest::qWait(250);
  if (tile->isVisible())
    qFatal("undo on filtered screen failed");
  click("all-outputs");
  auto saved = point("tile-0");
  QTest::mouseClick(&view, Qt::MiddleButton, Qt::NoModifier, saved);
  QTest::qWait(200);
  QTest::keyClick(&view, Qt::Key_Escape);
  QTest::qWait(220);
  QTest::mouseClick(&view, Qt::RightButton, Qt::NoModifier, point("tile-0"));
  QTest::qWait(200);
  if (root->property("enlarged").isNull())
    qFatal("preview failed");
  QTest::keyClick(&view, Qt::Key_Escape);
  QTest::qWait(250);
  auto start = point("tile-0");
  auto monitor = point("monitor-HDMI-A-1");
  QTest::mousePress(&view, Qt::LeftButton, Qt::NoModifier, start);
  QTest::mouseMove(&view, (start + monitor) / 2, 40);
  QTest::mouseMove(&view, monitor, 40);
  QTest::qWait(150);
  if (find(find, root, "workspace-9"))
    qFatal("workspace selector unexpectedly present");
  QTest::mouseRelease(&view, Qt::LeftButton, Qt::NoModifier, monitor);
  QTest::qWait(220);
  if (find(find, root, "move-feedback")->isVisible() ||
      tile->property("client").toMap().value("ws") != "8")
    qFatal("active workspace move failed");
  QTest::keyClick(&view, Qt::Key_Z, Qt::ControlModifier);
  QTest::qWait(220);
  click("monitor-DP-1");
  if (!find(find, root, "tile-0")->isVisible())
    qFatal("undo failed");
  if (!root->property("opened").toBool())
    qFatal("drag opened a window");
  QTest::mouseClick(&view, Qt::LeftButton, Qt::NoModifier, point("tile-0"));
  if (root->property("opened").toBool())
    qFatal("single click did not open window");
  fprintf(stderr, "canvas gestures OK\n");
  app.exit(0);
});
