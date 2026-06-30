import UIKit
import SpriteKit
import GoogleMobileAds

class GameViewController: UIViewController {

    private weak var gameScene: GameScene?
    private var bannerView: BannerView!
    private var rewardedAd: RewardedAd?

    // MARK: - Lifecycle

    override func loadView() {
        view = SKView(frame: UIScreen.main.bounds)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        guard let skView = view as? SKView else { return }

        let scene = GameScene(size: view.bounds.size)
        scene.scaleMode  = .aspectFill
        scene.adDelegate = self
        gameScene        = scene

        skView.presentScene(scene)
        skView.ignoresSiblingOrder = true
        skView.showsFPS            = false
        skView.showsNodeCount      = false

        MobileAds.shared.start()
        setupBanner()
        loadRewardedAd()
    }

    // MARK: - Banner Ad

    private func setupBanner() {
        bannerView = BannerView(adSize: AdSizeBanner)
        bannerView.adUnitID           = "ca-app-pub-REDACTED"
        bannerView.rootViewController = self
        bannerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bannerView)
        NSLayoutConstraint.activate([
            bannerView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            bannerView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
        bannerView.load(Request())
    }

    // MARK: - Rewarded Ad

    private func loadRewardedAd() {
        RewardedAd.load(
            with: "ca-app-pub-REDACTED",
            request: Request()
        ) { [weak self] ad, error in
            guard error == nil, let ad else { return }
            self?.rewardedAd = ad
            self?.rewardedAd?.fullScreenContentDelegate = self
        }
    }

    // MARK: - Status bar / orientation

    override var prefersStatusBarHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
}

// MARK: - GameSceneAdDelegate

extension GameViewController: GameSceneAdDelegate {
    func requestRewardedAd() {
        guard let ad = rewardedAd else {
            gameScene?.showAdNotAvailable()
            return
        }
        ad.present(from: self) { [weak self] in
            self?.gameScene?.resumeAfterReward()
            self?.loadRewardedAd()
        }
    }
}

// MARK: - FullScreenContentDelegate

extension GameViewController: FullScreenContentDelegate {
    func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) {
        loadRewardedAd()
    }

    func ad(_ ad: FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: Error) {
        rewardedAd = nil
        loadRewardedAd()
    }
}
