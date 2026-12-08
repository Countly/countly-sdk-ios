## XX.XX.XX
* Added Session Replay as its own library, "CountlySessionReplay" in the Swift package and the "Countly/SessionReplay" subspec. (Experimental!)
* It records what the app's screens show as boxes, colors and text, never as pictures of the screen, together with touches, and sends a recording for a Behaviour study or when a trigger set in the SDK behavior settings fires.
* Typed text is never recorded, and a secure text field, a password or a code, is recorded with the same number of placeholders whatever its length.
* Turn it on with "enableWithConfig:" of "CountlySessionReplay", before or after the SDK starts, and control it with "start", "stop", "sendRecordingWithReason:", "maskView:" and "blockView:".
* SwiftUI screens are recorded as their layout: where texts, pictures, shapes and canvases are, and the colors of shapes and backgrounds, never what a text says. This also holds on iOS 26 and later, where SwiftUI draws without views.
* Added the "CountlySessionReplaySwiftUI" library with the "countlyMask()" and "countlyBlock()" view modifiers, and "CountlySessionReplayMarkerView", an invisible view that masks or blocks the part of the screen it covers. (Experimental!)
* Recording starts only after the "CLYConsentSessionReplay" consent is given, also when consents are not required.
* Needs the Countly iOS SDK of the same release.
