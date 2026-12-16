#!/usr/bin/env bash
set -e
cd "$(dirname "$0")"
flutter create --org com.example --project-name flutter_adblock_vpn \
  --platforms=android,macos app
cp -rf overlay/. app/
rm -f app/test/widget_test.dart
cd app
flutter pub get
# Daftarkan AdBlockChannel.swift + blocklist.txt ke project Xcode macOS
# (flutter create tidak tahu soal file native tambahan kita).
/usr/bin/ruby -e '
path = "macos/Runner.xcodeproj/project.pbxproj"
src = File.read(path)
unless src.include?("AdBlockChannel.swift")
  src.sub!("/* Begin PBXBuildFile section */\n") do
    "/* Begin PBXBuildFile section */\n" \
    "\t\tAABB00010000000000000001 /* blocklist.txt in Resources */ = {isa = PBXBuildFile; fileRef = AABB00000000000000000001 /* blocklist.txt */; };\n" \
    "\t\tAABB00020000000000000002 /* AdBlockChannel.swift in Sources */ = {isa = PBXBuildFile; fileRef = AABB00030000000000000003 /* AdBlockChannel.swift */; };\n"
  end
  src.sub!("/* End PBXFileReference section */") do
    "\t\tAABB00000000000000000001 /* blocklist.txt */ = {isa = PBXFileReference; fileEncoding = 4; lastKnownFileType = text; path = blocklist.txt; sourceTree = \"<group>\"; };\n" \
    "\t\tAABB00030000000000000003 /* AdBlockChannel.swift */ = {isa = PBXFileReference; fileEncoding = 4; lastKnownFileType = sourcecode.swift; path = AdBlockChannel.swift; sourceTree = \"<group>\"; };\n" \
    "/* End PBXFileReference section */"
  end
  src.sub!("\t\t\t\t33CC11122044BFA00003C045 /* MainFlutterWindow.swift */,\n") do
    "\t\t\t\t33CC11122044BFA00003C045 /* MainFlutterWindow.swift */,\n" \
    "\t\t\t\tAABB00030000000000000003 /* AdBlockChannel.swift */,\n" \
    "\t\t\t\tAABB00000000000000000001 /* blocklist.txt */,\n"
  end
  src.sub!("\t\t\t\t33CC10F62044A3C60003C045 /* MainMenu.xib in Resources */,\n") do
    "\t\t\t\t33CC10F62044A3C60003C045 /* MainMenu.xib in Resources */,\n" \
    "\t\t\t\tAABB00010000000000000001 /* blocklist.txt in Resources */,\n"
  end
  src.sub!("\t\t\t\t33CC11132044BFA00003C045 /* MainFlutterWindow.swift in Sources */,\n") do
    "\t\t\t\t33CC11132044BFA00003C045 /* MainFlutterWindow.swift in Sources */,\n" \
    "\t\t\t\tAABB00020000000000000002 /* AdBlockChannel.swift in Sources */,\n"
  end
  File.write(path, src)
  puts "pbxproj: AdBlockChannel.swift + blocklist.txt terdaftar"
else
  puts "pbxproj: sudah terdaftar"
end
'
echo
echo "Selesai."
echo "  Android: cd app && flutter run -d <device>"
echo "  macOS  : cd app && flutter run -d macos"
