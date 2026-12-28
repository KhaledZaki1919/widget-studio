import GoogleMobileAds
import SwiftUI
import UIKit

public struct NativeAdItem {
    let ad: NativeAd

    init(_ ad: NativeAd) { self.ad = ad }

    @MainActor
    public func card(label: String) -> some View { NativeAdCard(ad: ad, label: label) }
}

/// A native ad in the app's colors and shapes, but never like a template: it has the "Ad" label, the advertiser, a button
/// and Google's AdChoices mark (which the SDK draws in the free corner).
struct NativeAdCard: UIViewRepresentable {
    let ad: NativeAd
    let label: String

    func makeUIView(context: Context) -> NativeAdCardView {
        let view = NativeAdCardView()
        view.show(ad, label: label)
        return view
    }

    func updateUIView(_ view: NativeAdCardView, context: Context) {
        if view.nativeAd !== ad { view.show(ad, label: label) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: NativeAdCardView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let size = uiView.systemLayoutSizeFitting(CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                                                  withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        return CGSize(width: width, height: size.height)
    }
}

final class NativeAdCardView: NativeAdView {
    private let badge = PaddedLabel()
    private let advertiser = UILabel()
    private let media = MediaView()
    private let icon = UIImageView()
    private let headline = UILabel()
    private let body = UILabel()
    private let button = UIButton(configuration: .filled())
    private var ratio: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        build()
    }

    private func style(_ label: UILabel, _ text: UIFont.TextStyle, _ color: UIColor, lines: Int, bold: Bool = false) {
        let font = UIFont.preferredFont(forTextStyle: text)
        label.font = bold ? UIFontMetrics(forTextStyle: text).scaledFont(for: .systemFont(ofSize: UIFont.preferredFont(
            forTextStyle: text, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize, weight: .semibold)) : font
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = lines
    }

    private func build() {
        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = 20
        layer.cornerCurve = .continuous
        clipsToBounds = true

        style(badge, .caption1, .label, lines: 1, bold: true)
        badge.backgroundColor = .tertiarySystemFill
        badge.layer.cornerRadius = 6
        badge.clipsToBounds = true
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        badge.setContentHuggingPriority(.required, for: .horizontal)
        style(advertiser, .caption1, .secondaryLabel, lines: 1)
        style(headline, .headline, .label, lines: 2)
        style(body, .subheadline, .secondaryLabel, lines: 3)
        media.contentMode = .scaleAspectFit
        icon.contentMode = .scaleAspectFill
        icon.layer.cornerRadius = 10
        icon.layer.cornerCurve = .continuous
        icon.clipsToBounds = true
        button.configuration?.cornerStyle = .capsule
        button.configuration?.titleLineBreakMode = .byTruncatingTail
        // The SDK handles the taps of every asset.
        button.isUserInteractionEnabled = false

        let top = UIStackView(arrangedSubviews: [badge, advertiser])
        top.spacing = 8
        top.alignment = .center
        let words = UIStackView(arrangedSubviews: [headline, body])
        words.axis = .vertical
        words.spacing = 2
        let row = UIStackView(arrangedSubviews: [icon, words])
        row.spacing = 12
        row.alignment = .top
        let stack = UIStackView(arrangedSubviews: [top, media, row, button])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        // Room for AdChoices in the top trailing corner.
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14)
        top.isLayoutMarginsRelativeArrangement = true
        top.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 28)
        addSubview(stack)
        let bottom = stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        bottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor), bottom,
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            icon.widthAnchor.constraint(equalToConstant: 44), icon.heightAnchor.constraint(equalToConstant: 44),
            // Google asks for at least 120 points for a video.
            media.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        headlineView = headline
        bodyView = body
        iconView = icon
        callToActionView = button
        mediaView = media
    }

    func show(_ ad: NativeAd, label: String) {
        badge.text = label
        // App ads name the store instead of an advertiser.
        advertiser.text = ad.advertiser ?? ad.store
        advertiserView = ad.advertiser == nil ? nil : advertiser
        storeView = ad.advertiser == nil && ad.store != nil ? advertiser : nil
        headline.text = ad.headline
        body.text = ad.body
        body.isHidden = ad.body == nil
        icon.image = ad.icon?.image
        icon.isHidden = ad.icon?.image == nil
        button.configuration?.title = ad.callToAction
        button.isHidden = ad.callToAction == nil
        media.mediaContent = ad.mediaContent
        // Wide pictures keep their shape; tall ones are fitted inside, so an ad never fills the screen.
        let shape = ad.mediaContent.aspectRatio > 0 ? max(ad.mediaContent.aspectRatio, 1.5) : 1.91
        ratio?.isActive = false
        ratio = media.heightAnchor.constraint(equalTo: media.widthAnchor, multiplier: 1 / shape)
        ratio?.priority = UILayoutPriority(999)
        ratio?.isActive = true
        // Last: it makes the assets count as this ad's.
        nativeAd = ad
    }
}

private final class PaddedLabel: UILabel {
    private let inset = UIEdgeInsets(top: 3, left: 7, bottom: 3, right: 7)

    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: inset)) }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + inset.left + inset.right, height: size.height + inset.top + inset.bottom)
    }
}
