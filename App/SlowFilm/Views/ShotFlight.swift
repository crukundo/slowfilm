import SwiftUI
import UIKit

/// Shows each new photo on its way from the viewfinder to the contact sheet button.
///
/// The picture turns into its negative as it flies. The negative rests on the button
/// while the darkroom works, then fades away to show the finished photo underneath.
///
/// Core Animation draws all of it. That runs outside the app, so the flight stays
/// smooth while the camera and the darkroom keep the app busy.
struct ShotFlight: UIViewRepresentable {
    /// The newest photo still in the darkroom, or nil when there is none.
    let shot: LatentShot?
    /// Where the picture starts and where it lands, in screen coordinates.
    let from: CGRect
    let to: CGRect
    let reduceMotion: Bool

    func makeUIView(context: Context) -> ShotFlightView { ShotFlightView() }

    func updateUIView(_ view: ShotFlightView, context: Context) {
        view.show(shot, from: from, to: to, reduceMotion: reduceMotion)
    }
}

final class ShotFlightView: UIView {
    private var picture: Picture?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ShotFlightView is created in code.")
    }

    func show(_ shot: LatentShot?, from screenStart: CGRect, to screenEnd: CGRect, reduceMotion: Bool) {
        guard let shot else {
            develop()
            return
        }
        guard window != nil, !screenEnd.isEmpty else { return }
        let start = convert(screenStart, from: nil)
        let end = convert(screenEnd, from: nil)

        if let picture, picture.id == shot.id {
            // The same photo. Keep a resting negative on the button if the layout moves.
            if picture.hasLanded, picture.frame != end { picture.frame = end }
            return
        }

        // A picture still in the air lands at once, and waits under the new one.
        // A negative that is already fading carries on by itself.
        var earlier: Picture?
        if let picture, !(picture.hasLanded && picture.isDeveloped) {
            picture.land(at: end)
            earlier = picture
        }

        let flies = !reduceMotion && !screenStart.isEmpty
        let new = Picture(shot: shot, frame: flies ? start : end)
        addSubview(new)
        picture = new

        guard flies else {
            // No flight. The negative fades in on the button.
            new.land(at: end)
            new.alpha = 0
            UIView.animate(withDuration: 0.3, delay: 0, options: .curveEaseInOut) {
                new.alpha = 1
            } completion: { _ in
                earlier?.removeFromSuperview()
                self.landed(new)
            }
            return
        }

        UIView.animate(springDuration: 0.5, bounce: 0) {
            new.frame = end
            new.layer.cornerRadius = Theme.Radius.control
        } completion: { _ in
            earlier?.removeFromSuperview()
            self.landed(new)
        }
        // The picture stays itself for the first part of the flight, then turns.
        UIView.animate(withDuration: 0.3, delay: 0.1, options: .curveEaseInOut) {
            new.negative.alpha = 1
        }
    }

    private func landed(_ picture: Picture) {
        guard !picture.hasLanded else { return }
        picture.hasLanded = true
        // The darkroom finished while the picture was in the air.
        // Let the negative rest for a moment, so the eye sees it before it develops.
        if picture.isDeveloped { fade(picture, after: 0.35) }
    }

    /// The darkroom has finished. The negative gives way to the photo underneath.
    private func develop() {
        guard let picture, !picture.isDeveloped else { return }
        picture.isDeveloped = true
        if picture.hasLanded { fade(picture, after: 0) }
    }

    /// Slowly, as a print comes up in a tray.
    private func fade(_ picture: Picture, after delay: TimeInterval) {
        UIView.animate(withDuration: 0.9, delay: delay, options: .curveEaseInOut) {
            picture.alpha = 0
        } completion: { _ in
            picture.removeFromSuperview()
            if self.picture === picture { self.picture = nil }
        }
    }
}

/// 1 photo: the picture the viewfinder showed, with its negative on top.
private final class Picture: UIView {
    let id: Int
    let negative: UIImageView
    private let positive: UIImageView
    var hasLanded = false
    var isDeveloped = false

    init(shot: LatentShot, frame: CGRect) {
        id = shot.id
        positive = UIImageView(image: shot.picture)
        negative = UIImageView(image: shot.negative)
        super.init(frame: frame)
        clipsToBounds = true
        layer.cornerRadius = Theme.Radius.surface
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = UIColor(Theme.hairline).cgColor
        for view in [positive, negative] {
            view.frame = bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.contentMode = .scaleAspectFill
            view.clipsToBounds = true
            addSubview(view)
        }
        negative.alpha = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Picture is created in code.")
    }

    /// Puts the picture on the button as a negative, without animation.
    func land(at end: CGRect) {
        for view in [self, positive, negative] { view.layer.removeAllAnimations() }
        frame = end
        layer.cornerRadius = Theme.Radius.control
        negative.alpha = 1
        alpha = 1
    }
}
