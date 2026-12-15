Pod::Spec.new do |s|
  s.name = 'Countly'
  s.version = '26.8.1'
  s.license = { :type => 'MIT', :file => 'LICENSE' }
  s.summary  = 'Countly is an innovative, real-time, open source mobile analytics platform.'
  s.homepage = 'https://github.com/Countly/countly-sdk-ios'
  s.social_media_url = 'https://twitter.com/gocountly'
  s.author = {'Countly' => 'hello@count.ly'}
  s.source = { :git => 'https://github.com/Countly/countly-sdk-ios.git', :tag => s.version.to_s }

  s.requires_arc = true
  s.default_subspecs = 'Core'
  s.ios.deployment_target = '15.0'
  s.osx.deployment_target = '12.0'
  s.watchos.deployment_target = '9.0'
  s.tvos.deployment_target = '15.0'
  s.visionos.deployment_target = '1.0'

  s.subspec 'Core' do |core|
    core.source_files = '*.{h,m}'
    core.public_header_files = 'Countly.h', 'CountlyUserDetails.h', 'CountlyConfig.h', 'CountlyFeedbackWidget.h', 'CountlyRCData.h', 'CountlyRemoteConfig.h', 'CountlyViewTracking.h', 'CountlyExperimentInformation.h', 'CountlyAPMConfig.h', 'CountlySDKLimitsConfig.h', 'Resettable.h', "CountlyCrashesConfig.h", "CountlyCrashData.h", "CountlyContentBuilder.h", "CountlyExperimentalConfig.h", "CountlyContentConfig.h", "CountlyFeedbacks.h"
    core.preserve_path = 'countly_dsym_uploader.sh'
    core.resource_bundles = { 'Countly' => ['PrivacyInfo.xcprivacy'] }
    core.ios.frameworks = ['Foundation', 'UIKit', 'UserNotifications', 'CoreLocation', 'WebKit', 'CoreTelephony', 'WatchConnectivity']
    core.visionos.frameworks = ['Foundation', 'UIKit', 'UserNotifications', 'CoreLocation', 'WebKit']
  end

  s.subspec 'NotificationService' do |ns|
    ns.source_files = 'CountlyNotificationService.{m,h}'
    ns.ios.deployment_target = '15.0'
    ns.ios.frameworks = ['Foundation', 'UserNotifications']
  end

  s.subspec 'Otel' do |otel|
    otel.source_files = 'CountlyOtel/**/*.{h,m}'
    otel.public_header_files = 'CountlyOtel/include/*.h'
    otel.resource_bundles = { 'CountlyOtel' => ['CountlyOtel/PrivacyInfo.xcprivacy'] }
    otel.dependency 'Countly/Core'
  end

end
