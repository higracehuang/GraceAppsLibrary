#if DEBUG && canImport(UIKit) && !os(watchOS)
import UIKit

/// A mock full-screen rewarded ad view controller used during automated UI and unit testing
/// to verify rewarded unlock timing, dismissal without reward, and pass granting without hitting live ad networks.
@MainActor
public final class MockRewardedAdViewController: UIViewController {
    private let placementTitle: String
    private let onComplete: @MainActor (_ earnedReward: Bool) -> Void
    private var hasCompleted = false

    public init(
        placementTitle: String = "Sponsored Reward",
        onComplete: @escaping @MainActor (_ earnedReward: Bool) -> Void
    ) {
        self.placementTitle = placementTitle
        self.onComplete = onComplete
        super.init(nibName: nil, bundle: nil)
        self.modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.accessibilityIdentifier = "mockRewardedAd"

        let titleLabel = UILabel()
        titleLabel.text = placementTitle
        titleLabel.font = .systemFont(ofSize: 22, weight: .bold)
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityIdentifier = "mockRewardedAdTitle"
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let subtitleLabel = UILabel()
        subtitleLabel.text = "Mock Rewarded Video Ad"
        subtitleLabel.font = .systemFont(ofSize: 15, weight: .regular)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.textAlignment = .center
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        var claimConfig = UIButton.Configuration.filled()
        claimConfig.title = "Claim Pass & Close"
        claimConfig.cornerStyle = .medium
        let claimButton = UIButton(configuration: claimConfig)
        claimButton.accessibilityIdentifier = "claimRewardedAdButton"
        claimButton.addTarget(self, action: #selector(claimTapped), for: .touchUpInside)

        var closeWithoutRewardConfig = UIButton.Configuration.bordered()
        closeWithoutRewardConfig.title = "Close Without Reward"
        closeWithoutRewardConfig.cornerStyle = .medium
        let dismissWithoutRewardButton = UIButton(configuration: closeWithoutRewardConfig)
        dismissWithoutRewardButton.accessibilityIdentifier = "dismissRewardedAdWithoutRewardButton"
        dismissWithoutRewardButton.addTarget(self, action: #selector(dismissWithoutRewardTapped), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [
            titleLabel,
            subtitleLabel,
            claimButton,
            dismissWithoutRewardButton
        ])
        stack.axis = .vertical
        stack.spacing = 16
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28)
        ])
    }

    @objc private func claimTapped() {
        finish(earnedReward: true, animated: true)
    }

    @objc private func dismissWithoutRewardTapped() {
        finish(earnedReward: false, animated: true)
    }

    private func finish(earnedReward: Bool, animated: Bool) {
        guard !hasCompleted else { return }
        hasCompleted = true
        let completion = self.onComplete
        if presentingViewController != nil {
            dismiss(animated: animated) {
                MainActor.assumeIsolated {
                    completion(earnedReward)
                }
            }
        } else {
            completion(earnedReward)
        }
    }

    /// Simulates claiming the reward and dismissing the ad in automated tests.
    public func simulateRewardAndDismiss() {
        finish(earnedReward: true, animated: false)
    }

    /// Simulates closing the rewarded ad early without earning the reward in automated tests.
    public func simulateDismissWithoutReward() {
        finish(earnedReward: false, animated: false)
    }
}
#endif
