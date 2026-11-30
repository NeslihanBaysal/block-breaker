import UIKit
import SpriteKit
import GoogleMobileAds

class GameViewController: UIViewController {

    private weak var gameScene: GameScene?
    private var bannerView: BannerView!
    private var rewardedAd: RewardedAd?
    private var loadingOverlay: UIView?

    // MARK: - Lifecycle

    override func loadView() {
        view = SKView(frame: UIScreen.main.bounds)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        guard let skView = view as? SKView else { return }

        showLoadingOverlay()

        let scene = GameScene(size: view.bounds.size)
        scene.scaleMode  = .aspectFill
        scene.adDelegate = self
        gameScene        = scene

        scene.onSceneReady = { [weak self] in
            // Minimum 1.4 s so the spinner is visible for at least one full rotation
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                self?.hideLoadingOverlay()
            }
        }

        skView.presentScene(scene)
        skView.ignoresSiblingOrder = true
        skView.showsFPS            = false
        skView.showsNodeCount      = false

        MobileAds.shared.start()
        setupBanner()
        loadRewardedAd()
    }

    // MARK: - Loading Overlay

    private func showLoadingOverlay() {
        let overlay = UIView(frame: view.bounds)
        overlay.backgroundColor = UIColor(red: 0.031, green: 0.031, blue: 0.102, alpha: 1)
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        // Icon
        let icon = UIImageView(image: UIImage(named: "LaunchIcon"))
        icon.contentMode = .scaleAspectFit
        icon.layer.cornerRadius = 22
        icon.clipsToBounds = true
        icon.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(icon)

        // Title
        let title = UILabel()
        title.text      = "Block Breaker"
        title.font      = UIFont(name: "AvenirNext-Heavy", size: 30)
                          ?? UIFont.boldSystemFont(ofSize: 30)
        title.textColor = UIColor(red: 0.35, green: 0.90, blue: 1.0, alpha: 1)
        title.textAlignment = .center
        title.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(title)

        // Custom spinning arc
        let spinner = makeSpinner()
        spinner.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(spinner)

        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: overlay.centerYAnchor, constant: -70),
            icon.widthAnchor.constraint(equalToConstant: 120),
            icon.heightAnchor.constraint(equalToConstant: 120),

            title.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            title.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 16),

            spinner.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            spinner.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 24),
            spinner.widthAnchor.constraint(equalToConstant: 44),
            spinner.heightAnchor.constraint(equalToConstant: 44),
        ])

        view.addSubview(overlay)
        loadingOverlay = overlay
    }

    private func makeSpinner() -> UIView {
        let size: CGFloat = 44
        let container = UIView(frame: CGRect(x: 0, y: 0, width: size, height: size))
        let center    = CGPoint(x: size / 2, y: size / 2)
        let radius: CGFloat = 17

        // Faint track
        let track = CAShapeLayer()
        track.path        = UIBezierPath(arcCenter: center, radius: radius,
                                          startAngle: 0, endAngle: 2 * .pi,
                                          clockwise: true).cgPath
        track.fillColor   = UIColor.clear.cgColor
        track.strokeColor = UIColor(white: 1, alpha: 0.12).cgColor
        track.lineWidth   = 3
        container.layer.addSublayer(track)

        // Animated cyan arc (270°)
        let arc = CAShapeLayer()
        arc.path        = UIBezierPath(arcCenter: center, radius: radius,
                                        startAngle: -.pi / 2,
                                        endAngle:   -.pi / 2 + 1.5 * .pi,
                                        clockwise: true).cgPath
        arc.fillColor   = UIColor.clear.cgColor
        arc.strokeColor = UIColor(red: 0.35, green: 0.90, blue: 1.0, alpha: 1).cgColor
        arc.lineWidth   = 3
        arc.lineCap     = .round
        container.layer.addSublayer(arc)

        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue    = 0
        spin.toValue      = 2 * Double.pi
        spin.duration     = 1.0
        spin.repeatCount  = .infinity
        arc.add(spin, forKey: "spin")

        return container
    }

    private func hideLoadingOverlay() {
        UIView.animate(withDuration: 0.45, delay: 0,
                       options: .curveEaseOut, animations: {
            self.loadingOverlay?.alpha = 0
        }, completion: { _ in
            self.loadingOverlay?.removeFromSuperview()
            self.loadingOverlay = nil
        })
    }

    // MARK: - Banner Ad

    private func setupBanner() {
        bannerView = BannerView(adSize: AdSizeBanner)
        bannerView.adUnitID           = AdConfig.bannerID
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
            with: AdConfig.rewardedID,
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

// MARK: - Ad configuration

/// Ad unit IDs are injected from Config/Secrets.xcconfig via Info.plist.
private enum AdConfig {
    static let bannerID = value(for: "GADBannerAdUnitID")
    static let rewardedID = value(for: "GADRewardedAdUnitID")

    private static func value(for key: String) -> String {
        guard let id = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              id.hasPrefix("ca-app-pub-") else {
            assertionFailure("\(key) is missing. Copy Config/Secrets.example.xcconfig to Config/Secrets.xcconfig.")
            return ""
        }
        return id
    }
}
