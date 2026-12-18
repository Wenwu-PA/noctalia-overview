// Requests own the shared buffer until ready/failed, even if a delegate disappears.
class ScreencopyView : public QQuickPaintedItem {
    Q_OBJECT
    Q_PROPERTY(QString captureSource READ source WRITE setSource NOTIFY sourceChanged)
    Q_PROPERTY(bool live READ live WRITE setLive NOTIFY liveChanged)
    Q_PROPERTY(bool hasContent READ hasContent NOTIFY contentChanged)
    QString client;
    QImage picture;
    bool active = false, pending = false;
    QTimer timer;
    struct Request {
        QPointer<ScreencopyView> view;
        QString target;
        Frame *frame;
        wl_buffer *buffer = nullptr;
        void *data = MAP_FAILED;
        uint32_t format = 0, width = 0, height = 0, stride = 0, flags = 0;
        size_t bytes = 0;
        void finish(bool ok) {
            if (view) {
                view->pending = false;
                if (view->client == target && !target.isEmpty()) {
                    QImage result;
                    if (ok && data != MAP_FAILED) {
                        bool bgr = format == WL_SHM_FORMAT_ABGR8888 || format == WL_SHM_FORMAT_XBGR8888;
                        bool alpha = format == WL_SHM_FORMAT_ABGR8888 || format == WL_SHM_FORMAT_ARGB8888;
                        auto fmt =
                            bgr ? (alpha ? QImage::Format_RGBA8888_Premultiplied : QImage::Format_RGBX8888)
                                : (alpha ? QImage::Format_ARGB32_Premultiplied : QImage::Format_RGB32);
                        QImage image((uchar *)data, width, height, stride, fmt);
                        auto size = view->size().toSize().expandedTo(QSize(192, 192));
                        result = image.scaled(size, Qt::KeepAspectRatio, Qt::SmoothTransformation);
                        if (result.constBits() == data)
                            result = result.copy();
                        if (flags & 1)
                            result.flip(Qt::Vertical);
                    }
                    view->setImplicitSize(width, height);
                    // Keep the preview texture stable while its tile is animated.
                    view->setTextureSize(result.size());
                    view->picture = result;
                    view->update();
                    emit view->contentChanged();
                    if (view && view->active && ok)
                        view->timer.start(100);
                } else if (!view->client.isEmpty())
                    view->timer.start(1);
            }
            if (buffer)
                wl_buffer_destroy(buffer);
            if (data != MAP_FAILED)
                munmap(data, bytes);
            hyprland_toplevel_export_frame_v1_destroy(frame);
            delete this;
        }
        void copy() {
            if (!width || !height || stride < width * 4 || width > 16384 || height > 16384 ||
                uint64_t(stride) * height > 268435456) {
                finish(false);
                return;
            }
            bytes = size_t(stride) * height;
            int fd = memfd_create("overview-preview", MFD_CLOEXEC);
            if (fd < 0 || ftruncate(fd, bytes)) {
                if (fd >= 0)
                    ::close(fd);
                finish(false);
                return;
            }
            data = mmap(nullptr, bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
            if (data == MAP_FAILED) {
                ::close(fd);
                finish(false);
                return;
            }
            auto pool = wl_shm_create_pool(shm, fd, bytes);
            ::close(fd);
            buffer = wl_shm_pool_create_buffer(pool, 0, width, height, stride, format);
            wl_shm_pool_destroy(pool);
            hyprland_toplevel_export_frame_v1_copy(frame, buffer, 1);
        }
    };
    void request() {
        if (client.isEmpty() || !exporter || !shm || pending)
            return;
        pending = true;
        auto frame = hyprland_toplevel_export_manager_v1_capture_toplevel(
            exporter, 0, uint32_t(client.toULongLong(nullptr, 0)));
        static const hyprland_toplevel_export_frame_v1_listener hooks = {
            [](void *d, Frame *, uint32_t fmt, uint32_t w, uint32_t h, uint32_t stride) {
                auto r = (Request *)d;
                r->format = fmt;
                r->width = w;
                r->height = h;
                r->stride = stride;
            },
            [](void *, Frame *, uint32_t, uint32_t, uint32_t, uint32_t) {},
            [](void *d, Frame *, uint32_t flags) { ((Request *)d)->flags = flags; },
            [](void *d, Frame *, uint32_t, uint32_t, uint32_t) { ((Request *)d)->finish(true); },
            [](void *d, Frame *) { ((Request *)d)->finish(false); },
            [](void *, Frame *, uint32_t, uint32_t, uint32_t) {},
            [](void *d, Frame *) { ((Request *)d)->copy(); }};
        hyprland_toplevel_export_frame_v1_add_listener(frame, &hooks, new Request{this, client, frame});
    }

  public:
    ScreencopyView() {
        timer.setSingleShot(true);
        connect(&timer, &QTimer::timeout, this, &ScreencopyView::request);
    }
    void paint(QPainter *p) override { p->drawImage(boundingRect(), picture); }
    Q_INVOKABLE void copyPreview(ScreencopyView *source) {
        picture = source ? source->picture : QImage();
        setImplicitSize(picture.width(), picture.height());
        update();
        emit contentChanged();
    }
    bool hasContent() const { return !picture.isNull(); }
    bool live() const { return active; }
    QString source() const { return client; }
    void setLive(bool value) {
        if (active == value)
            return;
        active = value;
        if (value)
            request();
        else
            timer.stop();
        emit liveChanged();
    }
    void setSource(QString c) {
        if (client == c)
            return;
        client = c;
        timer.stop();
        picture = {};
        update();
        emit sourceChanged();
        emit contentChanged();
        if (!c.isEmpty())
            request();
    }
  signals:
    void sourceChanged();
    void contentChanged();
    void liveChanged();
};
