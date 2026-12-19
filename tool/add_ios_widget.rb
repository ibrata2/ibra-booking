# IBRA Center — يضيف هدف ويدجيت «الحجوزات القريبة» (WidgetKit) لمشروع Xcode بعد flutter create.
# الاستخدام (من جذر المشروع، بعد setup_platforms.py --edition center):
#   ruby tool/add_ios_widget.rb <رقم الإصدار> <رقم البناء>
require "xcodeproj"

version = ARGV[0] || "1.0.0"
build = ARGV[1] || "1"
name = "BookingWidget"
bundle = "com.ibraprogram.ibraCenter.#{name}"

project = Xcodeproj::Project.open("ios/Runner.xcodeproj")
if project.targets.any? { |t| t.name == name }
  puts "✓ #{name} موجود"
  exit 0
end
runner = project.targets.find { |t| t.name == "Runner" }

widget = project.new_target(:app_extension, name, :ios, "17.0", nil, :swift)
group = project.main_group.find_subpath(name, true)
group.set_source_tree("<group>")
group.set_path(name)
swift = group.new_reference("BookingWidget.swift")
group.new_reference("Info.plist")
group.new_reference("BookingWidget.entitlements")
widget.add_file_references([swift])

%w[WidgetKit SwiftUI AppIntents].each do |fw|
  ref = project.frameworks_group.new_file("System/Library/Frameworks/#{fw}.framework", :sdk_root)
  widget.frameworks_build_phase.add_file_reference(ref, true)
end

widget.build_configurations.each do |c|
  s = c.build_settings
  s["PRODUCT_BUNDLE_IDENTIFIER"] = bundle
  s["PRODUCT_NAME"] = "$(TARGET_NAME)"
  s["INFOPLIST_FILE"] = "#{name}/Info.plist"
  s["CODE_SIGN_ENTITLEMENTS"] = "#{name}/BookingWidget.entitlements"
  s["GENERATE_INFOPLIST_FILE"] = "NO"
  s["SWIFT_VERSION"] = "5.0"
  s["IPHONEOS_DEPLOYMENT_TARGET"] = "17.0"
  s["TARGETED_DEVICE_FAMILY"] = "1"
  s["MARKETING_VERSION"] = version
  s["CURRENT_PROJECT_VERSION"] = build
  s["SKIP_INSTALL"] = "YES"
  s["APPLICATION_EXTENSION_API_ONLY"] = "YES"
  s["LD_RUNPATH_SEARCH_PATHS"] = ["$(inherited)", "@executable_path/Frameworks", "@executable_path/../../Frameworks"]
  s["ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME"] = ""
  s["ENABLE_USER_SCRIPT_SANDBOXING"] = "NO"
  s["CODE_SIGN_STYLE"] = "Automatic"
  s.delete("ASSETCATALOG_COMPILER_WIDGET_BACKGROUND_COLOR_NAME")
end

# تضمين الويدجيت داخل التطبيق (PlugIns)
runner.add_dependency(widget)
embed = runner.copy_files_build_phases.find { |p| p.name == "Embed Foundation Extensions" } ||
        runner.new_copy_files_build_phase("Embed Foundation Extensions")
embed.symbol_dst_subfolder_spec = :plug_ins
bf = embed.add_file_reference(widget.product_reference, true)
bf.settings = { "ATTRIBUTES" => ["RemoveHeadersOnCopy"] }

# لازم يجي قبل «Thin Binary» حتى ما يصير Cycle بالبناء
phases = runner.build_phases
phases.delete(embed)
thin = phases.index { |p| p.respond_to?(:name) && p.name.to_s.include?("Thin Binary") }
thin ? phases.insert(thin, embed) : phases << embed

project.save
puts "✓ #{name} (#{bundle}) v#{version}+#{build}"
