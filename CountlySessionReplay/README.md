# Countly Session Replay for iOS

Session Replay for the [Countly iOS SDK](https://github.com/Countly/countly-sdk-ios). It records what the screens of
an app show as boxes, colors and text, never as pictures of the screen, together with touches, and sends a recording
for a Behaviour study or when a trigger set in the SDK behavior settings fires.

It is a separate library, so an app that does not record its screens carries none of this code. The core SDK works the
same without it.

## Requirements

- iOS 15 or newer. The library builds for the other platforms of the SDK and does nothing there.
- The Countly iOS SDK of the same release, which comes in as a dependency.
- A Countly server whose SDK behavior settings turn recording on. Until then nothing is recorded.
- The `CLYConsentSessionReplay` consent, when the app requires consent.
- The `CLYConsentClicks` consent too, for the rage clicks, which the SDK records while the screen is, also without
  `enableRageClickTracking`.

## Installation

Swift Package Manager: add the `countly-sdk-ios` package and its libraries to your app target:

```swift
.product(name: "Countly", package: "countly-sdk-ios"),
.product(name: "CountlySessionReplay", package: "countly-sdk-ios"),
// only for the SwiftUI modifiers
.product(name: "CountlySessionReplaySwiftUI", package: "countly-sdk-ios"),
```

CocoaPods: the `Countly/SessionReplay` subspec, from the repository, since new versions are no longer published to the
CocoaPods trunk:

```ruby
pod 'Countly/SessionReplay', :git => 'https://github.com/Countly/countly-sdk-ios.git', :tag => 'XX.XX.XX'
```

With CocoaPods the classes are part of the `Countly` module, so Swift code imports `Countly` instead of
`CountlySessionReplay`.

## Usage

Turn it on once, before or after the SDK starts. When the app requires consent, ask for its consent with the others:

```swift
import Countly
import CountlySessionReplay

let config = CountlyConfig()
// ...
config.consents = [CLYConsent.sessionReplay /* and the others the app asks for */]

CountlySessionReplay.sharedInstance().enable()

Countly.sharedInstance().start(with: config)
```

What is recorded and when is decided by the SDK behavior settings on the server: the share of devices that record, the
seconds kept before and after a trigger, the triggers, the daily limit and the masking level.

Every text is hidden until the masking level shows it: it becomes one `*` per character, and only its place, its look and
its length are recorded.

The settings can also name screens to hide more of: all their texts, or the whole screen, which is then recorded as one
empty box without touches. A screen goes by the name of its view, or of its view controller's class, so name the views that show something private.

They can also ask to hide only sensitive texts, for the whole app or for a screen: an email, a card number, an IBAN or a
phone number is then recorded only as what it is, such as `[email]`. Names, addresses, balances and other personal data
are not found, so hide the views or name the screens that show them.

Or they can show only the start or the end of each text: at most a third of it and ten characters, no digits, and nothing
of a text under six characters. The first letters of a name on its own show, so it hides less than masking every text.

Hide what a view shows:

```swift
let replay = CountlySessionReplay.sharedInstance()
replay.maskView(cardNumberLabel)   // its text becomes placeholders
replay.blockView(avatarImageView)  // the view and everything in it becomes an empty box
```

Where every text is hidden, show the parts that say nothing private:

```swift
replay.showView(priceListView)     // its texts, and those of the views in it, are recorded
```

What a user types, what is masked or blocked, and the screens the settings name stay hidden there, and an email, a card
number, an IBAN or a phone number is recorded only as what it is. `unshowView` takes it back. The mark stays on the view:
for a cell that is used again for other content, set or take it back each time the cell is filled.

For content that is not one view, lay a `CountlySessionReplayMarkerView` over it: it masks, or with
`mode = .block` blocks, the part of the screen it covers, takes no touches and is hidden from accessibility.

A touch that starts on something masked or blocked is not recorded. Where a finger goes on a keypad can
tell what is entered, so mask or block a keypad of your own as a whole, also where every text is hidden. What is masked keeps
the look it was first recorded with, so a key does not tell that it is pressed; its texts and its place still change.

### SwiftUI

The texts SwiftUI draws are never recorded as what they say, only as boxes where they are; shapes, backgrounds, pictures
and fields are recorded as in UIKit. The titles, tabs, menus and alerts of a SwiftUI screen are UIKit views, and their
texts are recorded like those of any other view. To hide more, add the `CountlySessionReplaySwiftUI` library (Swift
Package Manager only) and mark the views:

```swift
import CountlySessionReplaySwiftUI

Text(card.number).countlyMask()          // texts there become placeholders
AvatarView(user: user).countlyBlock()    // an empty box, nothing in it is recorded
Text(balance).countlyMask(isPrivate)     // follows the app's state
```

Put the modifier on a `drawingGroup()` or a `Canvas` itself, not on something inside it.

A recording can not read what a SwiftUI text says. To show one in recordings anyway, give the text the view shows; it
is drawn in place of the placeholder, and masking still applies to it. Give only text that may leave the device:

```swift
Text(product.name).countlyText(product.name)   // recorded as this text, where texts are shown
Text(price).countlyText(nil)                   // nil or empty keeps the placeholder
Text("Plans").countlyText("Plans", alwaysShown: true)   // also where every text is hidden
```

Send the last seconds of the screen when your own code decides it:

```swift
let recordingID = CountlySessionReplay.sharedInstance().sendRecording(withReason: "payment_declined")
```

Those seconds are kept in memory only. An error the app records itself can start a recording, but a crash that ends the
app gives none.

`stop` stops recording until `start` is called.

## Privacy

- What is typed in a text field or text view is never recorded: one `*` stands for each character, and a password or a
  one-time code is always the same number of `*`.
- Masking happens on the device. Text hidden by the masking level or by `maskView:` never leaves it.
- Touches on the keyboard are never recorded.
- Taps outside of what is hidden are sent while a Behaviour study that collects interactions or a triggered recording
  records: the place, the name of the tapped view and the words on it as the recording shows them. Taps in a window above
  the normal level are not sent, and one on a SwiftUI screen has words only on a text given with `countlyText`.
- Web views, maps, video and views drawn by other UI toolkits are recorded as boxes.

## Releases

The library is released together with the SDK, under the same tags, and its changes are listed in the
SDK's [CHANGELOG.md](../CHANGELOG.md).
