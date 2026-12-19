import CraCore
import SwiftUI
import UIKit

/// Reader and Summarize: both read the page's article (`Article`).
extension BrowserViewController {
    // MARK: Reader

    func toggleReader() {
        if readerView != nil { return closeReader() }
        guard let page = shownPage else { return }
        Article.extract(from: page.webView) { [weak self] article in
            guard let self, page === self.shownPage, let article, !article.text.isEmpty else { return }
            let reader = ReaderView(article: article)
            reader.onLink = { [weak self] url in
                self?.closeReader()
                page.webView.load(URLRequest(url: url))
            }
            reader.frame = self.pageContainer.bounds
            reader.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            reader.alpha = 0
            self.pageContainer.insertSubview(reader, belowSubview: self.pageDim)
            self.readerView = reader
            // Where no band shows, the bar and the time take Reader's colours while it is up.
            self.updateStatusBand()
            UIView.animate(withDuration: 0.22) { reader.alpha = 1 }
        }
    }

    func closeReader() {
        guard let reader = readerView else { return }
        readerView = nil
        updateStatusBand()
        UIView.animate(withDuration: 0.18) { reader.alpha = 0 } completion: { _ in reader.removeFromSuperview() }
    }

    // MARK: Summarize

    /// Whether a pinch may summarize the page on screen: the device can, and the site lets it.
    var pinchSummarizes: Bool {
        guard BrowseForMe.isAvailable, let page = shownPage, summaryHost == nil, !isSearching, switcher == nil else { return false }
        return settings.value.options(for: page.webView.url?.host).pinchToSummarize
    }

    func summarize() {
        guard let page = shownPage, summaryHost == nil else { return }
        let id = page.tabID
        let tab = store.tabs.first { $0.id == id }
        page.takeSnapshot(height: pageViewHeight) { [weak self] image in
            guard let self else { return }
            if let image { self.store.setSnapshot(image, for: id) }
            let model = SummaryModel(title: tab?.displayTitle ?? "", favicon: tab.flatMap { self.favicons.icon(for: $0.url) },
                                     snapshot: image ?? self.store.snapshot(id))
            model.close = { [weak self] in self?.closeSummary() }
            model.address = page.webView.url?.absoluteString
            model.share = { [weak self] text, rect in
                guard let self else { return }
                let share = UIActivityViewController(activityItems: [text], applicationActivities: nil)
                share.popoverPresentationController?.sourceView = self.view
                share.popoverPresentationController?.sourceRect = self.view.convert(rect, from: self.view.window)
                self.topPresenter.present(share, animated: true)
            }
            let folds = !UIAccessibility.isReduceMotionEnabled
            let host = UIHostingController(rootView: SummaryView(model: model, unfolds: folds))
            host.view.frame = self.view.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            host.view.alpha = 0
            self.summaryHost = host
            self.setNeedsStatusBarAppearanceUpdate()
            self.traceNewTabDrawer()
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            let present = {
                self.addChild(host)
                self.view.addSubview(host.view)
                host.didMove(toParent: self)
            }
            if folds {
                // Arc Search's fold, measured in the App Store preview (14.3–15.0 s): the page tips flat
                // into a strip at about half height, then the card unfolds there and rises into place.
                UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseIn]) {
                    self.pageContainer.transform3D = Self.foldedPageTransform(in: self.view.bounds)
                } completion: { _ in
                    present()
                    UIView.animate(withDuration: 0.2) { host.view.alpha = 1 } completion: { _ in
                        self.pageContainer.transform3D = CATransform3DIdentity
                    }
                }
            } else {
                // The page shrinks towards where its card sits while the summary screen comes in.
                present()
                UIView.animate(withDuration: 0.38, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0, options: []) {
                    host.view.alpha = 1
                    self.pageContainer.transform = Self.summaryCardTransform(in: self.view.bounds)
                } completion: { _ in
                    self.pageContainer.transform = .identity
                }
            }
            Article.extract(from: page.webView) { article in
                Task { @MainActor in
                    let result = await Summarizer.summarize(title: article?.title ?? model.title, text: article?.text ?? "")
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                        switch result {
                        case .success(let answer): model.state = .done(answer)
                        case .failure(let failure): model.state = .failed(failure)
                        }
                    }
                    if case .success = result { UINotificationFeedbackGenerator().notificationOccurred(.success) }
                }
            }
        }
    }

    /// The page tipped almost flat, hinged on a line at 52 % of the height (the preview's strip).
    static func foldedPageTransform(in bounds: CGRect) -> CATransform3D {
        var transform = CATransform3DIdentity
        transform.m34 = -1 / 900
        let hinge = bounds.height * (0.52 - 0.5)
        transform = CATransform3DTranslate(transform, 0, hinge, 0)
        transform = CATransform3DRotate(transform, .pi * 0.47, 1, 0, 0)
        return CATransform3DTranslate(transform, 0, -hinge, 0)
    }

    func closeSummary() {
        guard let host = summaryHost else { return }
        summaryHost = nil
        setNeedsStatusBarAppearanceUpdate()
        traceNewTabDrawer()
        pageContainer.transform = Self.summaryCardTransform(in: view.bounds)
        UIView.animate(withDuration: 0.32, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0, options: []) {
            host.view.alpha = 0
            self.pageContainer.transform = .identity
        } completion: { _ in
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
        }
    }

    /// The page scaled to the summary screen's 222 pt card, near the top.
    private static func summaryCardTransform(in bounds: CGRect) -> CGAffineTransform {
        let scale = 222 / max(1, bounds.width)
        let cardCentreY = bounds.height * 0.24
        return CGAffineTransform(translationX: 0, y: cardCentreY - bounds.midY).scaledBy(x: scale, y: scale)
    }

    // MARK: Browse for Me

    private static func browseCache(_ id: UUID) -> URL {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Browse", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(id.uuidString).html")
    }

    /// Fills a Browse for Me tab: its saved page when there is one, otherwise the loading screen
    /// while the page is made. When no answer comes, the tab becomes the search for the query.
    private static func browseCacheMarker(_ query: String) -> String {
        "<!-- cra-browse: \((query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query)) -->\n"
    }

    // MARK: The Browse for Me / search engine switch

    /// Works out which side the page on screen is (a Browse for Me tab, or the engine's results
    /// for a search) and lays the switch out again.
    func updateBrowseToggle() {
        let engine = settings.value.search
        if let page = shownPage, let tab = store.tabs.first(where: { $0.id == page.tabID }) {
            browseToggleState = MobileBrowseToggle.state(tabAddress: tab.url, pageURL: page.webView.url?.absoluteString, engine: engine)
        } else {
            browseToggleState = nil
        }
        if let state = browseToggleState { browseToggle.configure(side: state.side, engine: engine) }
        view.setNeedsLayout()
    }

    /// Above the bar at the right; only with the device's own model, and only while the page is
    /// on screen with its bar.
    /// `recheck` false is a frame of the bar's travel: whether the switch is offered cannot change
    /// then, and working it out asks the device's model, so the last answer stands.
    func layoutBrowseToggle(barTop: CGFloat, recheck: Bool = true) {
        browseToggle.frame = MobileBrowseToggle.frame(screenWidth: view.bounds.width, barTop: barTop)
        if recheck {
            browseToggleOffered = browseToggleState != nil && BrowseForMe.isAvailable && !isSearching && switcher == nil
                && !(shownPage?.isBrowsing ?? false) && readerView == nil
        }
        // It rides above the bar and goes with it, out of reach once the bar is not all there.
        browseToggle.alpha = browseToggleOffered ? 1 - barCollapse.progress : 0
        let live = browseToggleOffered && barCollapse.progress < 0.01
        if browseToggle.isUserInteractionEnabled != live {
            browseToggle.isUserInteractionEnabled = live
            browseToggle.accessibilityElementsHidden = !live
        }
    }

    func browseTogglePicked(_ side: MobileBrowseToggle.Side) {
        guard let page = shownPage, let state = browseToggleState else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        switch side {
        case .engine:
            page.load(settings.value.search.searchURL(state.query))
        case .browseForMe:
            let request = MobileBrowseForMe.Request(query: state.query)
            store.update(page.tabID, url: MobileBrowseForMe.tabAddress(query: request.query), title: request.query)
            browse(for: request, in: page)
            updateBrowseToggle()
        }
    }

    func browse(for request: MobileBrowseForMe.Request, in page: WebPage) {
        let id = page.tabID
        let incognito = store.tabs.first { $0.id == id }?.isIncognito ?? false
        let cacheKey = request.searchQuery
        let marker = Self.browseCacheMarker(cacheKey)
        if let saved = savedAnswer(for: id, cacheKey: cacheKey) {
            page.webView.loadHTMLString(saved, baseURL: nil)
            return
        }
        page.isBrowsing = true
        store.update(id, url: nil, title: request.query)
        let loading = BrowseLoadingView(query: request.query)
        loading.tabID = id
        loading.frame = pageContainer.bounds
        loading.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pageContainer.insertSubview(loading, belowSubview: pageDim)
        browseLoading?.removeFromSuperview()
        browseLoading = loading
        updateStatusBand()
        let engine = settings.value.search
        Task { @MainActor [weak self] in
            await BrowseForMe.run(request: request, engine: engine) { step in
                switch step {
                case .reading(let sites): loading.showReading(sites)
                case .making: loading.showMaking()
                case .done(let html, _):
                    page.isBrowsing = false
                    page.webView.loadHTMLString(html, baseURL: nil)
                    if !incognito { try? (marker + html).write(to: Self.browseCache(id), atomically: true, encoding: .utf8) }
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    // The page's cards slide up as the gradient fades (60fps.design's account of
                    // Arc Search's "AI generation loader"); just a fade with Reduce Motion.
                    let slides = !UIAccessibility.isReduceMotionEnabled
                    page.webView.alpha = 0
                    if slides { page.webView.transform = CGAffineTransform(translationX: 0, y: 80) }
                    UIView.animate(withDuration: 0.5, delay: 0.25, usingSpringWithDamping: 0.9, initialSpringVelocity: 0, options: []) {
                        page.webView.alpha = 1
                        page.webView.transform = .identity
                    }
                    UIView.animate(withDuration: 0.4, delay: 0.25, options: []) { loading.alpha = 0 } completion: { _ in
                        loading.removeFromSuperview()
                        if let self, self.browseLoading === loading {
                            self.browseLoading = nil
                            self.updateStatusBand()
                        }
                    }
                case .failed(let searchQuery):
                    page.isBrowsing = false
                    page.load(engine.searchURL(searchQuery))
                    UIView.animate(withDuration: 0.3) { loading.alpha = 0 } completion: { _ in
                        loading.removeFromSuperview()
                        if let self, self.browseLoading === loading {
                            self.browseLoading = nil
                            self.updateStatusBand()
                        }
                    }
                }
            }
        }
    }

    /// `id`'s saved Browse for Me page for `cacheKey`. The page names its query on its first line:
    /// a tab switched to the engine and back to Browse for Me for another query makes a new page.
    /// Incognito tabs keep none.
    private func savedAnswer(for id: UUID, cacheKey: String) -> String? {
        guard store.tabs.first(where: { $0.id == id })?.isIncognito == false,
              let saved = try? String(contentsOf: Self.browseCache(id), encoding: .utf8),
              saved.hasPrefix(Self.browseCacheMarker(cacheKey)) else { return nil }
        return saved
    }

    /// Whether Browse for Me's loading covers `id`'s page: until its answer is in, the tab opens
    /// from the tab row or a bar swipe as its picture, not as its page (`MobileTabCarousel.growth`).
    func browseLoadingCovers(_ id: UUID) -> Bool { browseLoading?.tabID == id }

    /// Whether showing `tab` would start Browse for Me making its answer, loading screen and all:
    /// a Browse for Me tab with no page started and no answer saved. A bar swipe brings it in as
    /// its picture, for the answer to start only once the tab is shown: the loading screen covers
    /// the page's container, so started for a neighbour it would cover the page on screen.
    func browseWouldStart(for tab: MobileTab) -> Bool {
        guard let request = MobileBrowseForMe.request(fromTabAddress: tab.url) else { return false }
        if let page = store.existingPage(tab.id), page.webView.url != nil || page.isBrowsing { return false }
        return savedAnswer(for: tab.id, cacheKey: request.searchQuery) == nil
    }

    // MARK: Pinch to Summarize

    @objc func pagePinched(_ pinch: UIPinchGestureRecognizer) {
        switch pinch.state {
        case .changed:
            // The page follows the fingers down to the card's size.
            let scale = min(1, max(0.5, pinch.scale))
            pageContainer.transform = CGAffineTransform(scaleX: scale, y: scale)
            pageContainer.layer.cornerRadius = (1 - scale) * 60
            pageContainer.clipsToBounds = true
        case .ended, .cancelled:
            let summarizes = pinch.state == .ended && pinch.scale < 0.78
            UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0, options: []) {
                self.pageContainer.transform = .identity
                self.pageContainer.layer.cornerRadius = 0
            }
            if summarizes { summarize() }
        default: break
        }
    }
}
