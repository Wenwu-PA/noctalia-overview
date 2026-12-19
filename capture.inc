// Requests own the shared buffer until ready/failed, even if a delegate disappears.
class ScreencopyView : public QQuickItem {
    Q_OBJECT
    Q_PROPERTY(QString captureSource READ source WRITE setSource NOTIFY sourceChanged)
    Q_PROPERTY(qreal captureScale READ captureScale WRITE setCaptureScale NOTIFY captureScaleChanged)
    Q_PROPERTY(bool live READ live WRITE setLive NOTIFY liveChanged)
    Q_PROPERTY(bool hasContent READ hasContent NOTIFY contentChanged)
    QString client;
    QImage picture;
    bool active = false, pending = false;
    QTimer timer, resizeTimer;
    bool textureDirty = true;
    qreal zoom = 1.0;

    QSize displayPixels() const {
        const auto scale = window() ? window()->effectiveDevicePixelRatio() : 1.0;
        return (size() * scale * zoom).toSize();
    }

    void storeFrame(const QImage &frame, bool inverted) {
        setImplicitSize(frame.width(), frame.height());
        const QSize pixels = displayPixels();
        // Keep the source intact until layout has established the real tile size.
        if (pixels.isEmpty() || (pixels.width() >= frame.width() && pixels.height() >= frame.height()))
            picture = frame.copy();
        else
            picture = frame.scaled(pixels, Qt::KeepAspectRatio, Qt::SmoothTransformation);
        if (picture.constBits() == frame.constBits())
            picture = picture.copy();
        if (inverted)
            picture.flip(Qt::Vertical);
        // Mask only when receiving a frame, never while panning or zooming.
        if (width() > 0 && height() > 0 && !picture.isNull()) {
            if (!picture.hasAlphaChannel())
                picture.convertTo(QImage::Format_ARGB32_Premultiplied);
            const qreal radius = qMin(22.0, qMin(width(), height()) / 2);
            QPainter painter(&picture);
            painter.scale(picture.width() / width(), picture.height() / height());
            painter.setRenderHint(QPainter::Antialiasing);
            painter.setCompositionMode(QPainter::CompositionMode_Clear);
            QPainterPath corners;
            corners.addRect(boundingRect());
            corners.addRoundedRect(boundingRect(), radius, radius);
            painter.fillPath(corners, Qt::black);
        }
        textureDirty = true;
        update();
        emit contentChanged();
    }

    void geometryChange(const QRectF &rect, const QRectF &previous) override {
        QQuickItem::geometryChange(rect, previous);
        if (rect.size() == previous.size()) return;
        update();
        if (!client.isEmpty()) resizeTimer.start(85);
    }

    QSGNode *updatePaintNode(QSGNode *old, UpdatePaintNodeData *) override {
        auto node = static_cast<QSGImageNode *>(old);
        if (picture.isNull() || textureDirty) {
            delete node;
            node = nullptr;
        }
        if (picture.isNull()) return nullptr;
        if (!node) {
            auto texture = window()->createTextureFromImage(picture);
            if (!texture) return nullptr;
            node = window()->createImageNode();
            node->setOwnsTexture(true);
            node->setTexture(texture);
            node->setFiltering(QSGTexture::Linear);
            textureDirty = false;
        }
        node->setRect(boundingRect());
        return node;
    }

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
                    if (ok && data != MAP_FAILED && view->zoom > 0) {
                        bool bgr = format == WL_SHM_FORMAT_ABGR8888 || format == WL_SHM_FORMAT_XBGR8888;
                        bool alpha = format == WL_SHM_FORMAT_ABGR8888 || format == WL_SHM_FORMAT_ARGB8888;
                        auto fmt =
                            bgr ? (alpha ? QImage::Format_RGBA8888_Premultiplied : QImage::Format_RGBX8888)
                                : (alpha ? QImage::Format_ARGB32_Premultiplied : QImage::Format_RGB32);
                        QImage image((uchar *)data, width, height, stride, fmt);
                        view->storeFrame(image, flags & 1);
                    }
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
        if (client.isEmpty() || !exporter || !shm || pending || zoom <= 0)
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
        setFlag(ItemHasContents);
        resizeTimer.setSingleShot(true);
        connect(&resizeTimer, &QTimer::timeout, this, [this] {
            if (!isVisible() || client.isEmpty() || pending || zoom <= 0) return;
            if (picture.isNull()) {
                request();
                return;
            }
            auto pixels = displayPixels();
            auto native = QSizeF(implicitWidth(), implicitHeight()).toSize();
            if (pixels.isEmpty() || native.isEmpty()) return;
            auto desired = native.scaled(pixels, Qt::KeepAspectRatio).boundedTo(native);
            // Small zoom-out steps can reuse the higher resolution texture.
            if (desired.width() > picture.width() + 2 || desired.height() > picture.height() + 2 ||
                desired.width() * 1.5 < picture.width() || desired.height() * 1.5 < picture.height())
                request();
        });
        timer.setSingleShot(true);
        connect(&timer, &QTimer::timeout, this, &ScreencopyView::request);
    }
    qreal captureScale() const { return zoom; }
    void setCaptureScale(qreal value) {
        if (qFuzzyCompare(zoom, value)) return;
        zoom = value;
        if (zoom > 0 && !client.isEmpty())
            resizeTimer.start(85);
        else
            resizeTimer.stop();
        emit captureScaleChanged();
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
        resizeTimer.stop();
        textureDirty = true;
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
    void captureScaleChanged();
};
