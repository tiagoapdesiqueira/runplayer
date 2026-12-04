require 'json'

package = JSON.parse(File.read(File.join(__dir__, '..', 'package.json')))

Pod::Spec.new do |s|
  s.name           = 'RunplayerDownloader'
  s.version        = package['version']
  s.summary        = package['description']
  s.description    = package['description']
  s.license        = 'MIT'
  s.author         = { 'Tiago' => 'tiagoapdesiqueira@gmail.com' }
  s.homepage       = 'https://github.com/tiagoapdesiqueira/runplayer'
  s.platform       = :ios, '15.1'
  s.swift_version  = '5.9'
  s.source         = { :git => 'https://github.com/tiagoapdesiqueira/runplayer.git', :tag => s.version.to_s }
  s.static_framework = true

  s.dependency 'ExpoModulesCore'
  s.frameworks = 'AVFoundation', 'JavaScriptCore'
  s.vendored_frameworks = 'vendor/Python.xcframework'
  s.source_files = '*.{h,m,swift}'
  s.public_header_files = 'RunplayerPythonBridge.h'

  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'SWIFT_COMPILATION_MODE' => 'wholemodule'
  }
end

