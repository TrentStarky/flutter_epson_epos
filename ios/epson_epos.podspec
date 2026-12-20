#
# Run `pod lib lint epson_epos.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'epson_epos'
  s.version          = '0.2.0'
  s.summary          = 'Epson ePOS2 SDK for Flutter: printers, displays, scanners, cash changers and more.'
  s.description      = <<-DESC
Flutter plugin wrapping the Epson ePOS2 SDK: discovery (TCP, Bluetooth, USB), printing, status and
management of printers, and customer displays, scanners, card readers, cash changers and CAT terminals.
                       DESC
  s.homepage         = 'https://github.com/TrentStarky/flutter_epson_epos'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'TrentStarky' => 'https://github.com/TrentStarky' }
  s.source           = { :path => '.' }
  s.source_files     = 'epson_epos/Sources/epson_epos/**/*.swift'
  s.dependency 'Flutter'
  s.platform         = :ios, '13.0'
  s.swift_version    = '5.0'
  # Swift Package Manager builds the same sources from epson_epos/Package.swift.
  # Epson's dynamic framework (SDK 2.39+), imported in Swift as `libepos2`. CocoaPods embeds it in
  # the app. It links ExternalAccessory, CoreBluetooth and libxml2 itself and carries Epson's privacy manifest.
  s.vendored_frameworks = 'epson_epos/libepos2.xcframework'
  s.resource_bundles = { 'epson_epos_privacy' => ['epson_epos/Sources/epson_epos/PrivacyInfo.xcprivacy'] }

  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
end
