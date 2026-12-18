#
# Run `pod lib lint epson_epos.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'epson_epos'
  s.version          = '0.1.0'
  s.summary          = 'Discover Epson ePOS printers and print to them.'
  s.description      = <<-DESC
Flutter plugin wrapping the Epson ePOS2 SDK: printer discovery (TCP, Bluetooth, USB) and printing.
                       DESC
  s.homepage         = 'https://github.com/TrentStarky/flutter_epson_epos'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'TrentStarky' => 'https://github.com/TrentStarky' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  # ePOS2.h is copied from libepos2.xcframework so Swift sees the SDK through the module's umbrella header.
  s.public_header_files = 'Classes/**/*.h'
  s.dependency 'Flutter'
  s.platform         = :ios, '13.0'
  s.swift_version    = '5.0'
  s.static_framework = true
  s.vendored_frameworks = 'libepos2.xcframework'
  s.frameworks       = 'ExternalAccessory', 'CoreBluetooth'
  s.libraries        = 'xml2'
  s.resource_bundles = { 'epson_epos_privacy' => ['Resources/PrivacyInfo.xcprivacy'] }

  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
end
