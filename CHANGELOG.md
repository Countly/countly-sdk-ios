## XX.XX.XX
* ! Minor breaking change ! SDK behavior settings can now lift a consent requirement set with "requiresConsent", also while the SDK is running. Previously they could only turn the requirement on. The value given at start applies whenever the settings do not say whether consent is required, so leave the consent setting out of them when the app's own requirement has to hold.
* ! Minor breaking change ! User properties saved while consent is required and not given for "users" are now discarded. Previously they were kept until the consent was given. The SDK also saves them on its own, such as before it records an event and when the app goes to the background, so set them after the consent is given. Properties given in the configuration are still sent when the configuration also gives the consent.
* Added Session Replay as a separate library, "CountlySessionReplay" in the Swift package and the "Countly/SessionReplay" subspec, released with the SDK under the same tags. An app that does not add it carries none of its code. (Experimental!)
  * It records what the app's screens show as boxes, colors and text, never as pictures of the screen, together with touches, and sends a recording for a Behaviour study or when a trigger set in the SDK behavior settings fires.
  * Typed text is never recorded, and a secure text field, a password or a code, is recorded with the same number of placeholders whatever its length.
  * Turn it on with "enableWithConfig:" of "CountlySessionReplay", before or after the SDK starts, and control it with "start", "stop", "sendRecordingWithReason:", "maskView:" and "blockView:".
  * Record the texts of a view where every text is masked with "showView:". Typed text, masked and blocked views and the screens the SDK behavior settings name stay hidden, and an email, a card number, an IBAN or a phone number is recorded only as what it is.
  * Touches on the keyboard, and those that start on a masked or blocked view, are not recorded.
  * What is masked keeps the look it was first recorded with, so that a key of a masked keypad does not tell that it is pressed. Its texts, as placeholders, and its place still follow the screen.
  * On the screens the SDK behavior settings name, every text is hidden, or nothing is recorded but an empty box.
  * When the SDK behavior settings ask for it, for the app or for a screen, an email, a card number, an IBAN or a phone number in the texts of the screen, or in the label of a tapped control, is recorded only as what it is, such as "[email]". Other personal data, such as names, is not found.
  * When the SDK behavior settings ask for it, for the app or for a screen, only the start or the end of a text is recorded: at most a third of it and ten characters, no digits, and nothing of a text under six characters.
  * Recordings are sent with the parameter tampering protection checksum when "secretSalt" is set.
  * React Native screens built with its new architecture are recorded with their texts and borders.
  * SwiftUI screens are recorded as their layout: where texts, pictures, shapes and canvases are, and the colors of shapes and backgrounds, never what a text says unless the app gives it with "countlyText(_:)". This also holds on iOS 26 and later, where SwiftUI draws without views.
* Added the "CountlySessionReplaySwiftUI" library with the "countlyMask()", "countlyBlock()" and "countlyText(_:)" view modifiers, and "CountlySessionReplayMarkerView", an invisible view that masks or blocks the part of the screen it covers, or records there a text the app gives. (Experimental!)
* Added the "CLYConsentSessionReplay" consent. Session Replay records only after it is given, also when consents are not required. The consent state sent to the server now includes "session_replay".
* Added the "CLYConsentClicks" consent. The taps a Behaviour study records need it on top of "CLYConsentSessionReplay", and the consent state sent to the server includes it.
* Added the "rsid" parameter to the requests created while the screen is recorded.

* Added the "_has_hinge" metric on iOS, which tells whether the device is foldable: "true" on the iPhone Duo and "false" on other iPhones and iPads. Its key "CLYMetricKeyHasHinge" can be given in "customMetrics" to override it.

* Mitigated an issue where events sent by content were recorded without their duration, which left the average visible time of in-app messages and the average completion time of surveys empty.
* Mitigated an issue where the orientation was recorded once, when the SDK started, instead of at every session begin. With manual sessions or after a device ID change, later sessions had no orientation event.
* Mitigated an issue where content and feedback widgets were drawn with an extra shadow under them, which also darkened the backdrop of legacy modal content.
* Mitigated an issue where, on an iPhone held sideways, content and feedback widgets kept clear of the camera side of the screen only, so a close button at their top right could sit in the rounded corner of the screen, where it could not be tapped. They now keep clear of both sides.
* Mitigated an issue where, on devices with a camera cutout or a home indicator, content could be drawn lower or higher than designed, such as a centered modal sitting half the cutout's height lower, because the content page also kept clear of screen edges the SDK had already left out. Content still keeps clear of a status bar the app leaves visible, such as on an iPad or an iPhone without a camera cutout.
* Mitigated an issue where, on an iPhone with a camera cutout, the screen size sent with the content request for the orientation the device was not in was one cutout too wide or too short, so content placed for that orientation, such as after turning the device, could be laid out for the wrong size.
* Mitigated an issue where a content zone interval of 15 seconds, set with "setZoneTimerInterval:" or in SDK behavior settings, was ignored. 15 seconds is the smallest valid interval.
* Mitigated an issue where "presentNPS", "presentSurvey" and "presentRating" with a name, ID or tag showed the first widget of the type when no widget matched, and could take a name or tag match before the ID match. They now show the widget with that ID, else that name, else the first one with that tag, and no widget when nothing matches.
* Mitigated an issue where a consent requirement turned on or off in SDK behavior settings took effect only in part while the SDK was running. Turning it on now also ends the running session and views and drops running timed events that have no consent. Lifting it now also sends the location and downloads remote config values.
* Mitigated an issue where a running session did not end after session tracking was turned off in SDK behavior settings, so its last duration was not sent.
* Mitigated an issue where a view could end twice, with its time counted again, when all views were stopped while the app was in the background, such as when the app was terminated there.
* Mitigated an issue where a device ID change without merge kept the consents of the previous user while consent was not required. They applied to the new user once SDK behavior settings required consent again.
* Mitigated an issue where user properties set without the consent for "users" were sent for the next user after a device ID change without merge, once that user gave the consent.
* Mitigated an issue where user properties set without the consent for "users" held back the recorded events, which were then sent for the next user after a device ID change without merge.
* Mitigated an issue where events and user properties recorded while the app was in the background were sent for the next user when the device ID changed without merge before the app came back to the foreground.
* Mitigated an issue where user property values were wrong when a modifier was called more than once for a property before a save. Increments now add up, multiplications multiply, "max" keeps the highest value, "min" the lowest and "setOnce" the first. A different change for a property that already has a pending one now saves the pending changes first, so both reach the server.
* Mitigated an issue where one user property value that can not be sent, such as infinity or a list with a date in it, dropped all user properties waiting for the save. Such a value is now left out.

## 26.8.1
* Added content triggers. While the content zone is entered, an event, view, session, user property, recorded exception or consent change that starts a journey or campaign with content now requests that content immediately. Turn them off with "disableAutoContentTriggers" on the content config.
* Added "disableHealthCheck" to the init config for turning off the SDK health check.
* Added "enableRequestCompression" to the init config for sending requests gzip-compressed to servers that support it.
* Improved journey triggers set in SDK behavior settings. Their events and views now request content immediately, the same way as content triggers.

* Mitigated an issue where crashes were not passed on to crash reporting tools started before the SDK.
* Mitigated an issue where the "enter content zone" SDK behavior setting could exit a content zone the app entered. The setting now applies only when the SDK starts.
* Mitigated an issue where journey trigger events and views with keys longer than the key length limit never matched.
* Mitigated an issue where changing the device clock distorted the durations of sessions, views, timed events and traces.
* Mitigated an issue where events recorded with a negative duration kept it.
* Mitigated an issue where the orientation was not recorded at start, and not at all on iOS 27 in apps that use the UIScene lifecycle.
* Mitigated an issue where the health check sent the app version without the metrics consent.
* Mitigated an issue where the SDK could crash at start when the app bundle has no version string.
* Mitigated an issue where building the SDK produced nullability warnings.

## 26.8.0
* ! Minor breaking change ! Raised the minimum supported deployment targets to iOS 15, tvOS 15, watchOS 9 and macOS 12 (previously iOS 12, tvOS 12, watchOS 4 and macOS 10.14, and iOS 10 and tvOS 10 for "Countly-PL") for compatibility with Xcode 27. Apps targeting older versions are no longer supported and can keep using 26.1.4.
* ! Minor breaking change ! "changeDeviceIDWithMerge:" and "changeDeviceIDWithoutMerge:" now ignore nil, an empty string and "CLYDefaultDeviceID" instead of switching back to the default device ID.
* ! Minor breaking change ! A SIGPIPE the app neither ignores nor handles itself now ends the app after it is reported, as it would without the SDK. Previously the SDK reported it, kept the app running and turned automatic crash reporting off. An app that has to survive a broken pipe should ignore or handle SIGPIPE before starting the SDK.

* Added support for server requested SDK log gathering and connection tests. When consent is required, a gathered log line is uploaded only after the consent of the feature that wrote it is given, and a line no single feature wrote waits for both the events and the user details consent.
* Added support for SDK behavior settings that control automatic session tracking, automatic view tracking, automatic crash reporting and Journey Trigger Views, also for the running session. Automatic crash reporting can be turned on this way also for an app that does not list "CLYCrashReporting" in "features", and crash consent still applies.
* Added "userProfile" access on watchOS, tvOS and macOS.
* Added a new method "setGlobalContentSegmentation" on "CountlyContentBuilder" that sets a segmentation recorded with every content event and with the events and answers of NPS, survey and rating feedback widgets presented or reported through "CountlyFeedbackWidget", leaving out the keys widgets record as answers. The legacy "presentRatingWidgetWithID:" and "recordRatingWidgetWithID:" calls do not carry it. (Experimental!)
* Improved internal logging and changed the default log level from verbose to debug.
* Improved crash handling. The SDK's handlers now pass crashes on to the handlers they replaced, leave crash tools installed later, signals the app ignores and a SIGPIPE the app handles itself alone, and are removed by "halt".
* Improved state cleanup on "halt", which now also resets events, view tracking, remote config, location and the content state on visionOS, and puts back into the configuration given at start the values SDK behavior settings changed in it.

* Mitigated an issue where SDK behavior settings were ignored when the server response contained additional fields.
* Mitigated an issue where refreshing SDK behavior settings after the app returned from the background reset the configuration given at start until the next launch.
* Mitigated an issue where a setting removed from the SDK behavior settings in SDK Manager did not go back to the value given at start.
* Mitigated an issue where SDK behavior settings sent as false or 0, such as "log" or "dort", did not override the value given at start. The consent requirement stays the exception: SDK behavior settings can turn it on, but never turn off a requirement set with "requiresConsent".
* Mitigated an issue where the app could freeze instead of terminating on a crash after crash reporting was turned off at runtime or after "halt".
* Mitigated an issue where the app could freeze instead of terminating on a crash that happened inside the SDK's request handling or while the SDK held an internal lock. The SDK now waits at most 5 seconds for the crash report and sends it on the next start when it did not go out in time.
* Mitigated possible crashes, repeated on every start, when the server or a proxy answered a request with a JSON list instead of an object, when SDK behavior settings carried a null version, timestamp or list entry, and when the A/B testing helpers received an error answer.
* Mitigated a crash, repeated on every start, after "pictureLocalPath" was set to NSNull. As documented, NSNull now clears the picture on the server.
* Mitigated an issue where an event with a NaN or infinite sum, duration or segmentation value dropped every other event recorded with it. The invalid value is now left out.
* Mitigated an issue where "disableBackoffMechanism" took effect only while SDK behavior settings kept changing.
* Mitigated an issue where remote config values downloaded for the previous device ID were stored for the next one when the device ID changed during the download.
* Mitigated an issue where automatic view tracking did not end the previous view when the next one appeared, so views stayed open and reported no duration, or a very long one. This also covers the screen already on top when automatic view tracking starts, which now also honors the exclusion list.
* Mitigated an issue where automatic view tracking recorded the SDK's own content and feedback widget screen as a view.
* Mitigated an issue where events recorded while the app was inactive, for example under a system alert or in the app switcher, were reported as not visible on iOS, tvOS, visionOS and watchOS.
* Mitigated an issue where a feedback widget that failed to load was recorded as closed by the user, which could keep it hidden from that user.
* Mitigated an issue where "halt" in consent mode queued a request that withdrew every consent and unregistered the app from push notifications, and where "halt:" without clearing the storage dropped the requests queued since the last save.
* Mitigated an issue where the Journey Trigger content refresh and the "ecz" SDK behavior setting had no effect on visionOS.
* Mitigated an issue where the SDK's privacy manifest was not included in the Swift package, the CocoaPods pods or the framework. It now also declares the diagnostic data that SDK log gathering collects.
* Mitigated an issue where, with PLCrashReporter, crashes captured while crash consent or automatic crash reporting was off, or after "halt", were sent later. They are now discarded without calling "crashOccuredOnPreviousSessionCallback", and both PLCrashReporter callbacks run on the main thread.
* Mitigated an issue where certificate pinning was not applied to immediate requests such as SDK behavior settings, remote config, feedback widgets, content and health checks.
* Mitigated an issue where an auto stopped view running when the app went to the background could stop right after the app returned to the foreground.
* Mitigated an issue where health check counters of the previous app run were lost when a warning was logged before the SDK started.
* Mitigated an issue where a warning was logged when the app became active while a session was already running.
* Mitigated an issue where a local profile picture path was sent on macOS, tvOS and watchOS, where uploading a local picture is not supported.
* Mitigated a possible crash when SDK behavior settings updated filters or Journey Trigger lists while data was being recorded.
* Mitigated an issue where reserved events could be identified incorrectly on Intel based Macs.
* Mitigated an issue where a request queued while the request queue was finishing was sent only when the queue was triggered again, for example by the next session update, which could delay the content of Journey Trigger Events and Views.
* Mitigated an issue where, with location tracking turned off in the SDK behavior settings, the SDK queued a request without the app key at start. The server rejected it, and every request queued after it, the session begin included, was held back.
* Mitigated an issue where headers added with "addCustomNetworkRequestHeaders" were written into the "URLSessionConfiguration" of the configuration given at start, so a start with that configuration after "halt" still sent them.
* Mitigated a possible crash in "halt" while the health check state was being reset.
* Mitigated an issue where, when the SDK behavior settings turned the consent requirement on while the SDK was finishing its start, the consent state and the empty location were not sent.
* Fixed a bug where "halt" deleted every value the app itself stored in the standard user defaults. It now removes only the SDK's own values.
* Fixed a crash on visionOS when view tracking consent was given or cancelled.
* Fixed a crash on watchOS and macOS when calling "halt".
* Fixed macOS not starting a session when the app was not active at launch.
* Fixed visibility reporting and background session suppression on visionOS.
* Fixed view IDs returned by "startView" no longer resolving after the app was backgrounded and foregrounded, which made "stopViewWithID" fail and left the view reporting a new visit and a duration on every later foreground.

* Removed the following deprecated calls from "Countly":
  * "setNewDeviceID:onServer:", use "changeDeviceIDWithMerge:" or "changeDeviceIDWithoutMerge:" instead
  * "giveConsentForAllFeatures", use "giveAllConsents" instead
  * "recordHandledException:", use "recordException:" instead
  * "recordHandledException:withStackTrace:" and "recordUnhandledException:withStackTrace:", use "recordException:isFatal:stackTrace:segmentation:" instead
  * "recordView:" and "recordView:segmentation:", use "[views startAutoStoppedView:]" and "[views startAutoStoppedView:segmentation:]" instead
  * "addExceptionForAutoViewTracking:", use the "automaticViewTrackingExclusionList" config option instead
  * "removeExceptionForAutoViewTracking:" and "isAutoViewTrackingActive", which have no replacement
  * "presentFeedbackWidgetWithID:completionHandler:", use "presentRatingWidgetWithID:completionHandler:" instead
  * "getFeedbackWidgets:", use "[feedback getAvailableFeedbackWidgets:]" instead
  * "recordAttributionID:", use "recordIndirectAttribution:" with the "CLYAttributionKeyIDFA" key, or "recordDirectAttributionWithCampaignType:andCampaignData:" instead
  * "remoteConfigValueForKey:", use "[remoteConfig getValue:]" instead
  * "updateRemoteConfigWithCompletionHandler:", use "[remoteConfig downloadKeys:]" instead
  * "updateRemoteConfigOnlyForKeys:completionHandler:", use "[remoteConfig downloadSpecificKeys:completionHandler:]" instead
  * "updateRemoteConfigExceptForKeys:completionHandler:", use "[remoteConfig downloadOmittingKeys:completionHandler:]" instead
* Removed the following deprecated config options from "CountlyConfig":
  * "maxKeyLength", "maxValueLength", "maxSegmentationValues" and "crashLogLimit", use "setMaxKeyLength:", "setMaxValueSize:", "setMaxSegmentationValues:" and "setMaxBreadcrumbCount:" of "sdkInternalLimits" instead
  * "attributionID", use "indirectAttribution" with the "CLYAttributionKeyIDFA" key, or "campaignType" and "campaignData" instead
  * "enableRemoteConfig", use "enableRemoteConfigAutomaticTriggers" instead
  * "remoteConfigCompletionHandler", use "remoteConfigRegisterGlobalCallback:" instead
  * "enablePerformanceMonitoring", use "enableAppStartTimeTracking", "enableForegroundBackgroundTracking" and "enableManualAppLoadedTrigger" of "apm" instead
  * "enableServerConfiguration", which had no effect
* Removed the deprecated feature constant "CLYAutoViewTracking", use the "enableAutomaticViewTracking" config option instead

## 26.1.4
* Added support for reporting the app's current theme (light or dark) when presenting feedback widgets, rating widgets, and content, so they are displayed in matching conditions.
* Added visionOS support for feedback widgets (NPS, Survey, and Rating) and content.
* Added a content configuration option "disableRotation" on "CountlyContentConfig" that pins displayed content to the portrait layout.
* Calling "exitContentZone" now also closes content that is currently displayed, instead of only stopping content retrieval.

* Mitigated an issue where feedback widgets could be closed automatically after about a minute even while the user was still interacting with them.

## 26.1.3
* Added a content configuration option to reload the content web view when its load stalls, enabled via "enableContentReloadOnStall" on "CountlyContentConfig", with a configurable stall timeout "setContentReloadOnStallTimeout:" in milliseconds (default 1000).
* Added a content configuration option to disable pinch zoom, disabled via "disableZoom".
* Added a content configuration option to provide a handler for links opened from the content web view, so the app can route its own deep links instead of the SDK opening the system browser, set via "setContentURLHandler:".
* Improved link handling for content and feedback widgets, so links that carry their own query parameters, such as deep links, are parsed correctly.

## 26.1.2
* ! Minor breaking change ! Raised the minimum supported deployment target to iOS 12 and tvOS 12 (previously iOS 10 and tvOS 10) for compatibility with Xcode 26 and the iOS 26 SDK. Apps targeting iOS 10/11 or tvOS 10/11 are no longer supported.

* Added support for building against the iOS 26 SDK with Xcode 26.
* Added a new user properties functions on `CountlyUserDetails`:
  * `setProperty:value:` for setting a single predefined or custom user property.
  * `setProperties:` for setting multiple predefined and custom properties in one call.
* Added `providedUserProperties` to `CountlyConfig` to set initial user properties that are applied and saved automatically right after `start`.
* Added `setMaxValueSizePicture:` to `CountlySDKLimitsConfig` to control the maximum size of picture URLs and picture paths independently of other value limits (default 4096).
* Updated resolution extraction to accommodate iOS 26 deprecations.

* Mitigated a race condition in the request queue that could drop or duplicate requests.
* Mitigated an issue where non-queued requests were affected from request timeout settings.
* Mitigated an issue where default SDK behavior settings overrode user-provided SDK limits.
* Mitigated an issue where consent could be sent twice during initialization when enabled via SDK Behavior Settings.
* Mitigated an issue where content fetches and remote config requests could be sent while in temporary device ID mode, creating a `CLYTemporaryDeviceID` user on the server.

* Deprecated the direct property setters on `CountlyUserDetails`: `name`, `username`, `email`, `organization`, `phone`, `gender`, `pictureURL`, `pictureLocalPath`, `birthYear`, `custom`. Use `setProperty:value:` or `setProperties:` instead.
* Deprecated `set:value:`, `set:numberValue:`, `set:boolValue:` on `CountlyUserDetails`. Use `setProperty:value:` instead.
* Deprecated `unSet:` on `CountlyUserDetails`. Use `setProperty:value:` with an empty string `@""` to clear a property on the server.
* Deprecated the `+ user` class accessor on `Countly`. Use `Countly.sharedInstance.userProfile` instead.

## 26.1.1
* Added POST method support for contents. 
* Added robust resource loading checks before displaying content
* Added Content feature method `previewContent:(NSString *)contentId` (Experimental!).
* Improved refreshing contents.

## 26.1.0
* Added server-side listing filters support for controlling what data gets recorded:
  * Event filters (blacklist/whitelist) to control which events are recorded
  * User property filters (blacklist/whitelist) to control which user properties are recorded
  * Custom event segmentation filters to control which segmentation keys are recorded across all events
  * Custom event-specific segmentation filters to control segmentation keys per custom event
  * User property cache limit to limit the number of user properties recorded per request
* Added journey trigger events that automatically refresh content zones when journey trigger events are recorded
* Improved feedbacks response validation.
* Improved consent requirements and location info management when they updated from server configuration.

* Mitigated an issue about early health check requests in temporary ID mode.

## 25.4.10
* Mitigated an issue when returning from the external content link.

## 25.4.9
* Added a new config option disableViewRestartForManualRecording to disable auto close/restart behavior of manual views on app background/foreground actions.
* Added a new config option "setWebviewDisplayOption: WebViewDisplayOption" to control how Content and Feedback Widgets are presented.
  * IMMERSIVE mode (default): Full-screen display (except cutouts).
  * SAFE_AREA mode: Omits status bar, navigation bar and cutouts when displaying WebView.

* Mitigated an issue where multiple contents could have been displayed in parallel.

## 25.4.8
* Mitigated an issue where "giveAllConsent" did not include metrics consent.

## 25.4.7
* Added a new function "addCustomNetworkRequestHeaders: customHeaderValues" for providing or overriding custom headers after init.
* Updated user properties caching mechanism according to sessions.

* Mitigated a race condition that could happen when recording previous event name.

## 25.4.6
* Added the ability to record reserved events.
* Changed default log level from "CLYInternalLogLevelDebug" to "CLYInternalLogLevelVerbose".

* Mitigated a possible Health Check network log recording issue.

## 25.4.5
* Added "requestTimeoutDuration" init config parameter to change request timeout duration in seconds.
* Added a new function "sendMetricsRequest: metricsOverride" to send a manual metrics request, accessible through the instance.
* Added a new Consent option "CLYConsentMetrics" for controlling "sendMetricsRequest" method. (This has no effect on Session metrics.)

* Mitigated a possible health check recording issue.

## 25.4.4
* Improved Health Check metric information.
* Improved Content display mechanics.
* Improved CPU architecture detection capabilities.

* Mitigated an issue about app version info in Health Check metrics.
* Mitigated an SBS issue while in temporary ID mode.

## 25.4.3
* Mitigated an issue where SDK behavior settings were set to default when fetching for new config.
* Mitigated an issue where latest fetched behavior settings were replacing the current settings instead of merging.

## 25.4.2
* Added fullscreen support for feedback widgets.
* Added "disableSDKBehaviorSettingsUpdates" init config parameter to disable server config updates.
* Improved request queue handling with a built-in backoff mechanism which is enabled by default.
* Added "disableBackoffMechanism" init config parameter to disable backoff behavior.
* Added support for SDK health checks after initialization

## 25.4.1
* Mitigated an issue that could occur while serializing events to improve stability, performance and memory usage.

## 25.4.0
* ! Minor breaking change ! Removed UIDevice.currentDevice.identifierForVendor usage in device id generation. The SDK now exclusively uses random UUIDs for device id generation.
* ! Minor breaking change ! Server Configuration is now enabled by default. Changes made on SDK Manager > SDK Configuration on your server will affect SDK behavior directly.

* Added a Content feature method "refreshContentZone" that does a manual refresh.
* Extended server configuration capabilities of the SDK.
* Added a config parameter to provide server config in the initialization "sdkBehaviorSettings: NSString".

* Deprecated the experimental configuration function enableServerConfiguration and it will do nothing.

## 25.1.2
* Mitigated an issue where the safe area resolution was not correctly calculated for the content zone on certain iOS devices.

## 25.1.1
* Mitigated an issue while setting zone timer interval for content.

## 25.1.0
* Added dynamic resizing functionality for the content zone
* Added a config option to content (setZoneTimerInterval) to set content zone timer. (Experimental!)

* Improved management of content zone size for better responsiveness
* Fixed an issue where the build UUID and executable name were missing from crash reports

## 24.7.9
* Improved view tracking capabilities

## 24.7.8
* Added support for localization of content blocks.

* Mitigated an issue where visibility could have been wrongly assigned if a view was closed while going to background. (Experimental!)
* Mitigated an issue where the user provided URLSessionConfiguration was not applied to direct requests
* Mitigated an issue where a concurrent modification error could have happen when starting multiple stopped views
* Mitigated an issue that parsing internal content event segmentation.

## 24.7.7
* Changed the visibility tracking segmentation values to binary

## 24.7.6
* Mitigated an issue with experimental visibility tracking and previous name recording, ensuring they’re included even when no segmentation is provided in event or view recording.

## 24.7.5
* Mitigated an issue with content action json parsing due to json encoding
* Mitigated an issue where pausing a view resulted in a '0' view duration.
* Mitigated an issue where an internal timer was not reset when going to foreground for `autoStoppedViews`
* Mitigated an issue for `autoStoppedViews` could have not started when multiple views were open at the same time while going to foreground

## 24.7.4
* Added visionOS build support
* Added `CountlyFeedbacks:` interface with new view methods (Access with `Countly.sharedInstance.feedback`):
    * Method to present feedback widget (wih an optional widget selector(name, ID or tag) string and a Callback):
        * `presentNPS`
        * `presentSurvey`
        * `presentRating`
    * `getAvailableFeedbackWidgets` method to retrieve available feedback widgets with a completion handler.

* Mitigated an issue with the feedback widget URL encoding on iOS 16 and earlier, which prevented the widget from displaying
* Mitigated an issue with content fetch URL encoding on iOS 16 and earlier, which caused the request to fail
    
* Deprecated `getFeedbackWidgets` method, you should use `[feedback getAvailableFeedbackWidgets:]` method instead

## 24.7.3
* Added current view names to event segmentation based on the `enablePreviousNameRecording` (Experimental!)
* Updated the SDK to ensure compatibility with the latest server response models

## 24.7.2
* Automatic view pause/resumes are changed with stop/start for better data consistency.
* Added the config interface 'experimental' to group experimental features.
* Added a flag (enablePreviousNameRecording) to add previous event and view names as segmentation. (Experimental!)
* Added a flag (enableVisibilityTracking) to add app visibility info to views 
* Added Content feature methods:
	- enterContentZone, to start Content checks(Experimental!)
	- exitContentZone, to stop content checks (Experimental!)

## 24.7.1
* Added `enableTemporaryDeviceIDMode` config and post-initialization methods to enable temporary device ID mode
* Orientation info is now also sent during initialization
* Mitigated an issue where consent information was not sent when no consent was given during initialization
* Mitigated an issue where a session could have started if the SDK was initialized on the background and automatic session tracking was enabled
* Mitigated an issue where a session did not end when session consent was removed
* Mitigated an issue where disabling location did not work

## 24.7.0
* Implemented automatic sending of user properties to the server without requiring an explicit call to the `save` method
* Added `setID` method for changing device ID based on the device ID type
* Enhanced segmentation values to include additional supported data types beyond `NSString`
* Fixed web view caching issue for widgets

* Mitigated an issue where the terms and conditions URL (`tc` key) was sent without double quotes
* Mitigated an issue where remote config values are not updated after enrolling to a variant

## 24.4.2
* Improved crash filtering capabilities to include modifications on the crash report

## 24.4.1
* Added support for Feedback Widget terms and conditions

* Mitigated an issue where SDK limits could affect internal keys
* Mitigated an issue that enabled recording reserved events
* Mitigated an issue where timed events could have no ID
* Mitigated an issue where internal limits were not being applied to some values
* Mitigated an issue where the request queue could overflow while sending a request

* Removed timestamps from crash breadcrumbs

## 24.4.0
* Added `attemptToSendStoredRequests` method to combine all events in event queue into a request and attempt to process stored requests
* Added the iOS privacy manifest to the Countly SDK
* Added a separate SDK Limits Config with the following options:
    * `setMaxKeyLength`
    * `setMaxValueSize`
    * `setMaxBreadcrumbCount`
    * `setMaxSegmentationValues`
    * `setMaxStackTraceLineLength`
    * `setMaxStackTraceLinesPerThread`
    
* Fixed session duration inconsistency by incorporating checks for whether the session has started or not.

* Deprecated `maxKeyLength` initial config flag
* Deprecated `crashLogLimit` initial config flag
* Deprecated `maxValueLength` initial config flag
* Deprecated `maxSegmentationValues` initial config flag

## 24.1.0
* Added a separate APM Configs with following options:
    * `enableForegroundBackgroundTracking`
    * `enableAppStartTimeTracking`
    * `enableManualAppLoadedTrigger`
    * `setAppStartTimestampOverride:`
      
* Mitigated an issue in the symbol file uploading script where some dSYM files were archived without content
  
* Deprecated `enablePerformanceMonitoring` initial config flag

## 23.12.1
* dSYM uploading script now can upload multiple dSYM files if their location is provided
* Added support for Xcode 15 DWARF file environment variable changes while using dSYM upload script

## 23.12.0
* Added `disableLocation` initial config property to disable location tracking
* Added `addSegmentationToViewWithID:` in view interface for adding segmentation to an ongoing view
* Added `addSegmentationToViewWithName:` in view interface for adding segmentation to an ongoing view

* Fixed bug with "pauseViewWithID" call where it could go into a recursive loop

## 23.8.3
* Added `requestDropAgeHours` initial config property to set a time limit after which the requests would be removed if not sent to the server
* Added a call to enroll users to A/B tests when getting a remote config value: 'getValueAndEnroll'
* Added a call to enroll users to A/B tests when getting all remote config values: 'getAllValuesAndEnroll'
* Added app version in all API requests.

* Fixed sending '--' as carrier name due to platform changes from iOS version 16.4. This version and above will now not send any carrier information due to platform limitations.
* Mitigated an issue where users could not enroll to an A/B tests if enrollment request has failed

## 23.8.2
* Fixed rating feedback widget event key for widget closed event
* Added `testingDownloadExperimentInformation:` in remote config interface
* Added `testingGetAllExperimentInfo:` in remote config interface

## 23.8.1
* Expanded feedback widget functionality. Added ability to use rating widgets.
* Added functionality to access tags for feedback widgets.
* Fixed SPM public header issues of `CountlyViewTracking.h` 

## 23.8.0
* Added `CountlyViewTracking:` interface with new view methods:
    * `setGlobalViewSegmentation:`
    * `updateGlobalViewSegmentation:`
    * `startView:`
    * `startView:segmentation`
    * `startAutoStoppedView:`
    * `startAutoStoppedView:segmentation`
    * `stopViewWithName:`
    * `stopViewWithName:segmentation`
    * `stopViewWithID:`
    * `stopViewWithID:segmentation`
    * `pauseViewWithID:`
    * `pauseViewWithID:`
    * `stopAllViews:`
* Added `enableAllConsents` initial config property to give all consents at init time
* Added `giveAllConsents` method to give all consents
* Added `enableAutomaticViewTracking` config for automatic track views
* Added `automaticViewTrackingExclusionList` config for automatic view tracking exclusion list
* Added `globalViewSegmentation` config to add set global view segmentation.
* Added `enrollABOnRCDownload` config method to auto enroll users to AB tests when downloading RC values.
* Added `enableManualSessionControlHybridMode` config. With this mode 'updateSession' calls will automatically be handled by SDK for manual session handling.
* Deprecated `giveConsentForAllFeatures` method
* Deprecated `CLYAutoViewTracking` in config
* Deprecated existing view tracking methods and variables:  
    * `recordView:`
    * `recordView:segmentation`
    * `addExceptionForAutoViewTracking:`
    * `removeExceptionForAutoViewTracking:`
    * `isAutoViewTrackingActive`
    

## 23.6.2
* Fixed bug where init time provided global Remote config download callbacks were ignored
* Remote config values are now not erased anymore when removing remote config consent
* Added remaining request count 'rr' parameter when sending queued request.

## 23.6.1
* Fixed SPM public header issues of `CountlyRCData.h` and `CountlyRemoteConfig.h` 

## 23.6.0
* !! Major breaking change !! Automatically downloaded remote config values will no longer be automatically enrolled in their AB tests.
* Added `CountlyRemoteConfig:` interface with new remote config methods:
    * `getValue:`
    * `getAllValues:`
    * `registerDownloadCallback:`
    * `removeDownloadCallback:`
    * `downloadKeys:`
    * `downloadSpecificKeys:completionHandler`
    * `downloadOmittingKeys:completionHandler`
    * `enrollIntoABTestsForKeys:`
    * `exitABTestsForKeys:`
    * `testingGetAllVariants:`
    * `testingGetVariantsForKey:`
    * `testingDownloadVariantInformation:variantName:completionHandler`
    * `testingEnrollIntoVariant:`
    * `clearAll:`
* Added `enableRemoteConfigAutomaticTriggers` config for automatic remote config download
* Added `enableRemoteConfigValueCaching` config for caching of remote config
* Added `remoteConfigRegisterGlobalCallback` config to register remote config global callbacks during init.
* Added `getRemoteConfigGlobalCallbacks` config to get a list of remote config global callbacks.
* Deprecated `enableRemoteConfig` initial config flag
* Deprecated `remoteConfigCompletionHandler` in config
* Deprecated existing remote config methods: 
    * `remoteConfigValueForKey:`
    * `updateRemoteConfigWithCompletionHandler:`
    * `updateRemoteConfigOnlyForKeys:completionHandler`
    * `updateRemoteConfigExceptForKeys:completionHandler`

## 23.02.3
* Added back battery level reporting to crash reporting. Battery level is only reported if battery was enabled before.
* Added new methods for changing the device id: `changeDeviceIDWithMerge:`, `changeDeviceIDWithoutMerge:`.
* Fixed a bug where the app would crash if `city`, `countryCode` or `IP` in location was null.
* Deprecated existing method to change the device id: `setNewDeviceID:`
* Deprecated `attributionID` initial config flag
* Deprecated `recordAttributionID` method

## 23.02.2
* Added server configuration functionality. This is an experimental feature.
* Not reporting battery level in the crash handler to prevent hanging

## 23.02.1
* Added previous event ID and sending it with custom events.
* Updated default `maxSegmentationValues` from 30 to 100

## 23.02.0
* Added event IDs
* Added current and previous view IDs to events
* Added sending pending events before sending user details on `save` call.

## 22.09.0
* Deleted previously deprecated `userLoggedIn:` and `userLoggedOut` methods
* Added new exception recording methods: `recordException:`, `recordException:isFatal:`, `recordException:isFatal:stackTrace:segmentation:` 
* Deprecated existing exception recording methods: `recordHandledException:`, `recordHandledException:withStackTrace:`, `recordUnhandledException:withStackTrace:`
* Added `recordError:stackTrace:`, `recordError:isFatal:stackTrace:segmentation:` methods for Swift errors
  
* Other various improvements
  * Added device info to SDK initialization logs

## 22.06.2
* Added direct requests support
* Fixed missing remote config consent in consents request

* Other various improvements
  * Updated some pragma marks

## 22.06.1
* Fixed user details consent issue on SDK start
* Updated feedback widget internal webview design and layout

* Other various improvements
  * Updated HeaderDocs, internal logs, inline notes and pragma marks

## 22.06.0
* Added `CountlyAutoViewTrackingName` protocol for supporting custom view titles with AutoViewTracking
* Added `setNewURLSessionConfiguration:` method to be able change URL session configuraion on the go (thanks @angelix)
* Added ability to save user details on SDK initialization
* Added device ID type to every request being sent
* Fixed missing remote config consent
* Fixed auto view tracking for iOS 13+ PageSheet modal presentations
* Deleted previously deprecated and inoperative methods and config flags

* Other various improvements
  * Updated HeaderDocs, internal logs, inline notes and pragma marks
  * Updated Countly project settings for Xcode 13.4.1 (13F100)

## 21.11.2
* Added direct and indirect attribution
* Added platform info to default segmentation of push action events
* Added `recordRatingWidgetWithID:rating:email:comment:userCanBeContacted:` method to be able to manually record rating widgets
* Added macOS version info to `Countly.xcodeproj` (thanks @ntadej)
* Updated sending consent changes to inlude all current consents state
* Excluded Countly-PL.podspec from SPM manifest (thanks @harrisg) 
* Fixed possible SecTrustCopyExceptions leak
* Deprecated `presentFeedbackWidgetWithID:completionHandler:` method

## 21.11.1
* Fixed a crash when some default user detail properties are set to `NSNull` (thanks @lhunath)
* Updated README.md for minimum supported deployment targets

## 21.11.0
* Updated minimum supported OS versions as `iOS 10.0`, `tvOS 10.0`, `watchOS 4.0` and `macOS 10.14`
* Updated some deprecated API usage to get rid of warnings
* Added configurable internal limits `maxKeyLength`, `maxValueLength` and `maxSegmentationValues`
* Added `enableOrientationTracking` config for disabling automatic user interface orientation tracking
* Added `setNewHost:` method to be able change the host on the go
* Added `shouldIgnoreTrustCheck` config for self-signed certificates (thanks @centrinvest)
* Created additional `Countly-PL.podspec` for avoiding static framework issue on original `Countly.podspec` (thanks @multinerd)
* Implemented cancelling all consents when device ID is changed without a merge
* Implemented by-passing events consent for reserved internal events
* Discarded consent requirement for changing device ID
* Discarded auto metrics for Apple Watch
* Discarded `customHeaderFieldName` and `customHeaderFieldValue` config properties
* Discarded `setCustomHeaderFieldValue:` method
* Fixed missing nullability specifier on `CountlyCommon.h`
* Fixed missing info level logs on `CountlyFeedbackWidget` class
* Fixed missing info level logs on `CountlyUserDetails` class
* Deprecated `userLoggedIn:` and `userLoggedOut` methods
* Deprecated going back to default system device ID

* Other various improvements
  * Updated HeaderDocs, internal logs, inline notes and pragma marks
  * Updated Countly project settings for Xcode 13.1
  * Deleted previously deprecated methods and properties
  * Refactored `connectionType` method

## 20.11.3
* Added optional appear and dismiss callbacks for feedback widget presenting
* Added manually displayed and recorded feedback widgets support
* Fixed HTTP method check for feedback widget requests
* Implemented immediately sending of queued events when a widget event is recorded

## 20.11.2
* Added configurable internal log levels
* Added internal logs for approximate received and sent data size for requests
* Added numbers and boolean value types for custom user details methods
* Added `clearCrashLogs` method for clearing custom crash logs (breadcrumbs)
* Added `navigationItem`'s title as a view title fallback for view tracking 
* Added Mac Catalyst support
* Added selector precaution for `CountlyLoggerDelegate` method call
* Added precautions for nil values in custom user details methods
* Updated request successful check to consider response object
* Updated default `eventSendThreshold` as 100
* Fixed `UIApplicationState` usage for crashes occured on non-main thread
* Fixed clearing custom crash logs
* Fixed missing frameworks for `ns` subspec in `podspec` file 
* Fixed CountlyLoggerDelegate methods optionality
* Fixed view tracking exception view checking
* Fixed adding and removing view tracking exceptions on tvOS
* Fixed cast warnings for an APM method internal log

* Other various improvements
  * Updated HeaderDocs, internal logs, inline notes and pragma marks
  * Updated Countly project settings for Xcode 12.4

## 20.11.1
* Added `loggerDelegate` initial config property for receiving internal logs on production builds
* Fixed manual view tracking state clean up when view tracking consent is cancelled
* Updated `CountlyFeedbackWidget.h` as public header file in Xcode project file for Carthage 
* Added nullability specifiers for block parameters

## 20.11.0
* Added Surveys and NPS feedback widgets
* Added Swift Package Manager support
* Added `replaceAllAppKeysInQueueWithCurrentAppKey` method to replace all app keys in queue with the current app key
* Added `removeDifferentAppKeysFromQueue` method to remove all different app keys from the queue
* Added `deviceIDType` method to be able to check device ID type
* Added precaution and warning for `nil` crash report case
* Added `consents` initial config property
* Added device type metric
* Updated dismiss button design
* Fixed web view autoresizing mask for legacy feedback widgets
* Fixed a missing `CoreLocation` framework import
* Fixed unnecessary recreation of `NSURLSession` instances
* Fixed dismiss button layout
* Changed interface orientation change event consent from `Events` to `UserDetails`
* Changed remote config consent from `Any` to `RemoteConfig`
* Marked `pushTestMode` initial config property as `_Nullable`

* Other various improvements
  * Refactored picture upload data extraction
  * Suppressed an internal log for interface orientation change
  * Updated some constant key declarations for common use
  * Updated HeaderDocs, internal logs, inline notes and pragma marks
  
## 20.04.3
* Deprecated `recordLocation:`, `recordCity:andISOCountryCode:`, `recordIP:` methods
* Added new combined `recordLocation:city:ISOCountryCode:IP:` method for recording location related info
* Deprecated `enableAttribution` initial config flag
* Added `attributionID` initial config property
* Added `recordAttributionID:` method 
* Discarded IDFA usage on optional attribution feature
* Discarded `COUNTLY_EXCLUDE_IDFA` preprocessor flag
* Updated `PLCrashReporter` subspec dependency version specifier as `~> 1`

* Other various improvements
  * Updated HeaderDocs, internal logs, inline notes and pragma marks
  * Updated some initial config property modifiers as `copy`
  * Treated empty string `city`, `ISOCountryCode` and `IP` values as `nil`
  * Added warnings for the cases where `city` and `ISOCountryCode` code are not set as a pair

## 20.04.2
* Implemented overriding default metrics and adding custom ones 
* Fixed advertising tracking enabled check

* Other various improvements
  * Improved internal logs for pinned certificate check
  * Refactored extra slash check using `hasSuffix:` method
  * Renamed some app life cycle observing methods for clarity

## 20.04.1
* Added Application Performance Monitoring (Phase 1)
  * Manual network traces
  * Manual custom traces
  * Semi-automatic app start time trace
  * Automatic app foreground time trace
  * Automatic app background time trace
  * Consent handling for Application Performance Monitoring
* Added `COUNTLY_EXCLUDE_PUSHNOTIFICATIONS` flag to disable push notifications altogether in order to avoid App Store Connect warnings (thanks @grundleborg)
* Fixed an incorrect internal logging on SDK start
* Fixed location consent order to avoid some legacy Countly Server issue with location info being unavailable even after giving consent
* Improved `UIApplicationWillTerminateNotification` behaviour
* Prevented recording empty string as `city`, `ISOCountryCode` and `IP` for location info
* Applied `alwaysUsePOST` flag to feedback widget check requests
* Applied `alwaysUsePOST` flag to remote config requests

* Other various improvements
  * Deleted some unnecessary imports
  * Updated HeaderDocs, internal logs, inline notes and pragma marks 
  * Added missing frameworks to CocoaPods podspec
  * Added ability to override SDK name and version for bridge SDKs

## 20.04
* Added crash reporting feature for tvOS
* Added crash reporting feature for macOS
* Added crash reporting feature for watchOS
* Added optional crash reporting dependency PLCrashReporter for iOS 
* Added UI orientation tracking 
* Added crash filtering with regex
* Updated dSYM uploader script for accepting custom dSYM paths
* Updated enableAppleWatch flag default value for independent watchOS apps
* Fixed push notification consent method for macOS targets
* Fixed not appearing rich push notification buttons for some cases 
* Discarded OpenGL ES version info in crash reports 

* Other various improvements
  * Deleted an unnecessary UIKit import
  * Added precaution for possible nil lines in backtrace
  * Added precaution for possible nil OS name value
  * Replaced scheduledTimerWithTimeInterval call with timerWithTimeInterval (thanks @mt-rpranata)
  * Updated architerture method for crash reports
  * Updated CocoaPods podspec for core subspec approach
  * Updated feature, consent and push test mode specifiers as NSString typedefs
  * Updated HeaderDocs, internal logs, inline notes and pragma marks 

## 19.08
* Added temporary device ID mode
* Added support for Carthage
* Added custom URL session configuration support
* Added custom segmentation support on view tracking
* Added ability to change app key on the run
* Added ability to flush queues
* Added `pushTestMode` property and discarded `isTestDevice` property
* Fixed `WCSessionDelegate` interception
* Fixed title and message check in push notification payloads
* Fixed binary image name extraction for crash reports
* Fixed missing delegate forwarding for `userNotificationCenter:openSettingsForNotification:` method
* Fixed in-app alerts on iOS10+ devices when a silent notification with alert key arrives
* Discarded device ID persistency on Keychain
* Discarded OpenUDID device ID option
* Discarded IDFA device ID option
* Discarded zero IDFA fix
* Updated default device ID on tvOS as `identifierForVendor` 

* Other various improvements
  * Renamed `forceDeviceIDInitialization` flag as `resetStoredDeviceID`
  * Added lightweight generics for segmentation parameters
  * Added dSYM upload script to preserved paths in Podspec
  * Updated dSYM upload script to support paths with spaces     
  * Changed request cache policy to `NSURLRequestReloadIgnoringLocalCacheData`
  * Added battery level for watchOS 4.0+
  * Added JSON validity check before converting objects
  * Deleted unused `kCountlyCRKeyLoadAddress` constant
  * Improved internal logging in binary images processing for crash reports
  * Added persistency for generated `NSUUID`
  * Added precaution to prevent invalid requests from being added to queue
  * Discarded null check on request queue
  * Discarded all APM related files
  * Added length check for view tracking view name
  * Added length check for view tracking exceptions
  * Updated HeaderDocs, internal logs, inline notes and pragma marks 

## 19.02
* Added push notification support for macOS
* Added provisional push notification permission support for iOS12
* Added remote config feature
* Added `recordPushNotificationToken` method to be used after device ID changes
* Added `clearPushNotificationToken` method to be used after device ID changes
* Discarded `Push Open` event and replaced it with `Push Action` event
* Fixed push notification token not being sent on some iOS12 devices
* Fixed device ID change request delaying issue by discarding delay altogether
* Fixed internal view controller presenting failure when root view controller is not ready yet
* Fixed `openURL` freeze caused by iOS
* Fixed wrong `kCountlyQSKeyLocationIP` key in location info requests
* Fixed missing app key in feedback widget requests
* Fixed feedback widget dismiss button position

* Other various improvements
  * Discarded separate UIWindow usage for presenting feedback widgets
  * Added checksum to feedback widget requests
  * Improved internal logging for request queue

## 18.08
* Added feedback widgets support
* Added limit for number of custom crash logs (100 logs)
* Added limit for each custom crash log length (1000 chars)
* Added support for cancelling timed events
* Added support for recording fatal exceptions manually
* Added `userInfo` to crash report custom property
* Added delay before sending change device ID request (server requirement)
* Renamed `isAutoViewTrackingEnabled` as `isAutoViewTrackingActive`
* Fixed Xcode warnings for `askForNotificationPermission` method 
* Fixed `UIAlertController` leak in push notification manager
* Fixed `crashSegmentation` availability for manually recorded crashes
* Fixed `openURL:` call thread as main thread
* Updated minimum supported `macOS` version as `10.10`

* Other various improvements
  * Discarded separate `UIWindow` for presenting `UIAlertControllers`
  * Refactored `buildUUID` and `executableName` as properties
  * Refactored custom crash log array and date formatter
  * Updated HeaderDocs, inline notes, pragma marks 

## 18.04
* Added consent management for GDPR compliance
* Exposed device ID to be used for data export and/or removal requests
* Added precautions for SDK start state to prevent re-starting and early method calls
* Added mutability protection for core functions, configuration properties, events and user details
* Added `COUNTLY_EXCLUDE_IDFA` pre-processor flag to exclude IDFA references
* Added API availability checks and warnings for Apple Watch and Push Notifications
* Renamed `reportView:` method as `recordView:` 
* Fixed early ending of `UIBackgroundTask`
* Fixed getting file path form local storage URL (thanks @dsmo)
* Fixed not respecting `doNotShowAlertForNotifications` flag on iOS10+ devices
* Fixed not starting requests queue when `manualSessionHandling` is enabled
* Fixed `block implicitly retains self` warning in Star Rating
* Fixed local variable shadowing warnings
* Fixed Japanese language code for Star Rating dialog

* Other various improvements
  * Refactored all location info into Location Manager
  * Refactored `checkForAutoAsk` in Star Rating
  * Refactored event recording for consents compatibility
  * Refactored Apple Watch matching
  * Refactored auto view tracking
  * Added top view controller finding method
  * Replaced asserts with exceptions 
  * Deleted unneccessary method declarations in Push Notifications 
  * Deleted unnecessary reference for `WCSession.defaultSession.delegate`
  * Deleted unnecessary `TARGET_OS_OSX` definition
  * Standardized `nil` checks
  * Renamed and reordered some query string constants
  * Updated HeaderDocs, inline notes, pragma marks 
  * Performed whitespace cleaning

## 18.01

* Added `attribution` config
* Added recording city and country for GeoLocation
* Added recording explicit IP address for GeoLocation
* Added disabling GeoLocation
* Updated `recordLocation` method to override inital `location` config
* Fixed reserved key for IP address query string
* Fixed a `CoreTelephony` related crash due to an iOS bug
* Replaced `NSUserDefaults` with `NSCachesDirectory` on tvOS for persistency
* Improved auto dSYM uploader script
* Improved performance on stored request limit execution

* Other various improvements
  * Fixed a placeholder type specifier for `NSNumber`
  * Deleted unnecessary `CLYMessaging` definition
  * Deleted unnecessary strong ownership qualifiers
  * Added Hindu translation for star rating dialog
  * Added change log file
  * Updated user details and star rating reserved keys as constants
  * Updated `OpenGLESVersion` method return type as `NSString`
  * Updated time related types as `NSTimeInterval`
  * Updated HeaderDocs

## 17.09

* Updated for Xcode 9 and iOS 11
* Added symbolication support for crash reports
* Added Automatic dSYM Uploading script
* Added extension subspec for integrating Rich Push Notifications with CocoaPods
* Added nullability specifiers for better Swift compatibility
* Added 28 new system UIViewController subclass exception for Auto View Tracking
* Added convenience method for recording action event for manually handled notifications
* Added convenience method for recording handled exception with stack trace
* Added precaution for invalid event keys
* Added precaution for corrupt request strings
* Made Zero-IDFA fix optional
* Fixed a view tracking duration problem where duration being reported as timestamp
* Replaced `crashLog` method with `recordCrashLog` and added deprecated warning
* Changed dispatch queue type for opening external URLs

* Other various improvements
  * Added Bengali translation for star rating dialog
  * Updated metric, event, view tracking and crash report reserved keys as constants
  * Deleted unnecessary gitattributes file
  * Deleted duplicate Zero-IDFA const
  * Rearranged file imports
  * Updated HeaderDocs
  * Cleaned whitespace

## 17.05

* Added Rich Push Notifications support (attachments and custom action buttons)
* Added manual session handling
* Added URL escaping for custom device ID and other user defined properties
* Added support for accidental extra slash in host
* Added architecture, executable name and load address for crash reporting
* Added IP optional parameter
* Added SDK metadata to all request
* Switched to SHA256 for parameter tampering protection
* Discarded `recordUserDetails` method and combined it with `save` method
* Improved `AutoViewTracking` active duration calculation
* Improved Countly payload check in notification dictionary
* Fixed inner event timestamp for 32 bit devices
* Fixed token cleaning when user's permission changes
* Fixed checksum calculation for `zero-IDFA` fix case
* Fixed OS version metric for `tvOS`
* Fixed double `suspend` method call when user kills the app using App Switcher
* Fixed a compiler warning for `macOS` targets
* Fixed `AutoViewTracking` for `macOS` targets
* Fixed showing of multiple alerts in succession

* Other various improvements
  * Refactored picture upload data preparation from request string using `NSURLComponents`
  * Refactored `zero-IDFA` check
  * Refactored additional info to be sent with begin session request
  * Refactored checksum appending
  * Refactored URLSession generation
  * Refactored opening external URLs on main thread
  * Refactored device model identifier method
  * Refactored sending crash report into connection manager
  * Replaced `__OPTIMIZED__` flag with `DEBUG` flag for push notification test mode detection
  * Replaced boundary method with constant string
  * Replaced text based dismiss button with cross dismiss button for star-rating
  * Redefined request query string keys as constants
  * Redefined push notification reserved keys as constants
  * Redefined GET request max length as a constant
  * Redefined server input endpoint as a constant
  * Redefined push notification test mode values as enum
  * Standardized some integer types
  * Standardized target checking preprocessor macro usage
  * Deleted unnecessary `init` override in push manager
  * Deleted unnecessary `updateSessionPeriod` property in connection manager
  * Deleted unnecessary `starRatingDismissButtonTitle` config property
  * Deleted internal crash test methods
  * Added Czech and Latvian localization for star-rating dialog
  * Changed example host URL for rebranding compatibility
  * Updated handling of notification on `iOS9` and older
  * Updated alert key handling in push notification payload
  * Updated HeaderDocs
  * Cleaned whitespace

## 16.12

* Refactored push notifications  
  * Made integration more easy
  * Added iOS10 push notifications handling
  * Added convenience method for asking push notifications permission covers all iOS versions
  * Renamed feature name from `CLYMessaging` to `CLYPushNotifications`
  * Added configuration option `doNotShowAlertForNotifications` to disable push triggered alerts
  * Discarded complicated `UIUserNotificationCategory` actions
  * Added configuration option `sendPushTokenAlways` to record push token always (for sending silent notification to users without notification permission)
  * Discarded App Store URL fetching with `NSURLConnection`  
* Discarded iOS7 support and deprecated method calls
* Switched to runtime controlled internal logging instead of preprocessor flag
* Added AutoViewTracking support for tvOS
* Added view controller title and custom titleView support for AutoViewTracking
* Improved AutoViewTracking performance and Swift compatibility
* Refactored suspending for crash reporting
* Switched to async file save for suspending
* Added user login and logout convenience methods
* Added configuration option to enable Apple Watch related features
* Moved archiving of queued request into sync block to prevent a very rare occurring crash
* Refactored unsent session duration
* Added completion callback for automatically displayed star-rating dialog
* Partially fixed but temporarily disabled APM feature until server completely supports it
* Fixed too long exception name in crash reports on iOS10
* Other various improvements
  * Refactored starting method
  * Switched to separate window based alert controller displaying for push notifications and star-rating dialogs
  * Renamed constant kCountlyStarRatingButtonSize to prevent compile time conflicts
  * Renamed server input endpoint variable for white label SDK renamer script compatibility
  * Updated star-rating reserved event key
  * Added internal log for successful initialization with SDK name and version
  * Fixed unused `UIAlertViewAssociatedObjectKey` warning for macOS
  * Removed old deviceID zero-IDFA fixer redundant request
  * Added internal logging for connection type retrieval exception
  * Added exception type info to crash reports
  * Fixed duplicate exception adding for AutoViewTracking
  * Prevented Countly internal view controllers from being tracked by AutoViewTracking
  * Prefixed all category methods to prevent possible conflicts
  * Changed timer's runloop mode
  * Updated timestamp type specifier (thanks to @scottlaw)
  * Changed SDK metadata sending to begin_session only
  * Replaced empty string checks with length checks
  * Cleared nullability specifiers
  * Updated HeaderDocs
  * Cleaned whitespace

## 16.06.4

* Fixed iOS10 zero-IDFA problem
* Fixed TARGET_OS_OSX warning for iOS10 SDK on Xcode 8.
* Fixed ending of background tasks.
* Added parameter tampering protection.
* Added density metric.
* Added alwaysUsePOST config property for using POST method for all requests regardless of the data size.
* Added timezone.
* Switched to millisecond timestamp.
* Disabled server response dictionary check.
* Other minor improvements like better internal logging, standardization, whitespacing, code cleaning, commenting, pragma marking and HeaderDocing

## 16.06.3

* Fixed a persistency related crash
* Improved thread safety of request queue and events
* Added Star-Rating, the simplest form of feedback from users, both automatically and manually.
* Improved event recording performance and safety for APM and Auto View Tracking.
* Added custom HTTP header field support for requests, both on initial configuration and later.
* Standardized internal logging grammar and formatting for easier debugging
* Improved headerdocs grammar and formatting for easier integration and usage
* Fixed some static analyzer warnings

## 16.06.2

* Added Star-Rating, the simplest form of feedback from users, both automatically and manually.
* Improved event recording performance and safety for APM and Auto View Tracking.
* Added custom HTTP header field support for requests, both on initial configuration and later.
* Standardized internal logging grammar and formatting for easier debugging
* Improved headerdocs grammar and formatting for easier integration and usage
* Fixed some static analyzer warnings

## 16.06.1

* Added support for certificate pinning.
* Added deleting of user details properties on server by setting them as NSNull.
* Implemented switching between GET and POST depending on data size on requests.
* Fixed a URL encoding issue which causes problems for Asian languages and some JSON payloads.
* Fixed custom crash log formatter.

## 16.06

* Fixed a problem with changing device ID (for system generated device IDs)
* Added isTestDevice flag to mark test devices for Push Notifications
* Improved Auto View Tracking by ignoring non-visible foundation UIViewController subclasses
* Implemented manually adding exception UIViewController subclasses for Auto View Tracking
* Changed default device ID type for tvOS from IDFA to NSUUID
* Added stored requests limit
* Added optional parameters ISOCountryCode, city and location for advanced segmentation
* Discarded timed events persistency
* Added buildUUID and build number to Crash Reports
* Added SDK name (language-origin-platform) to all requests
* Changed default alert title for push messages
* Other minor improvements like better internal logging, standardization, whitespacing, code cleaning, commenting, pragma marking and HeaderDocing

# 16.02.01

* Swithed to POST method for all requests by default
* Fixed some issues with Crash Reporting persistency
* Fixed some issues with CocoaPods v1.0.0
* Other minor fixes and improvements

## 16.02

Completely re-written iOS SDK with watchOS, tvOS & OSX support
* APM
* Manual/Auto ViewTracking
* UserDetails modifiers
* watchOS 2 support
* tvOS support
* Configurable starting
* Custom or system provided (IDFA, IDFV, OpenUDID) device ID
* Changing/merging device ID on runtime
* Persistency without CoreData
* Various performance improvements and minor bugfixes

## 15.06.01

Updated CocoaPods spec

## 15.06

* Added WatchKit support
* Added CrashReporting support
* Fixed minor problems with Messaging
* Added manually ending sessions on background fetch
* Switched to Ubuntu version numbering
