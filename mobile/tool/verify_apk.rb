# frozen_string_literal: true

require 'open3'

path = File.expand_path(ARGV.fetch(0, 'build/app/outputs/flutter-apk/app-release.apk'))
abort "Missing APK: #{path}" unless File.file?(path)
abort 'Corrupt APK' unless system('unzip', '-tq', path)
files, status = Open3.capture2('unzip', '-Z1', path)
abort 'Cannot inspect APK' unless status.success?
entries = Hash.new(0)
files.each_line { |line| entries[line.chomp] += 1 }
required = %w[AndroidManifest.xml classes.dex assets/flutter_assets/AssetManifest.bin assets/flutter_assets/FontManifest.json]
%w[arm64-v8a armeabi-v7a x86_64].each do |abi|
  %w[libflutter.so libapp.so].each { |name| required << "lib/#{abi}/#{name}" }
end
missing = required.reject { |name| entries[name] == 1 }
abort "Missing or duplicate APK entries: #{missing.join(', ')}" unless missing.empty?
required.grep(/\.so$/).each do |entry|
  data, status = Open3.capture2('unzip', '-p', path, entry, binmode: true)
  abort "Invalid native library: #{entry}" unless status.success? && data.start_with?("\x7FELF")
end
puts "Verified Flutter release APK: #{path}"
