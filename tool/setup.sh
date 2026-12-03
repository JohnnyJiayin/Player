#!/usr/bin/env bash
# 生成 iOS / Android 平台工程并设置最低系统版本（iOS 13、Android 8.0 / API 26）。
# flutter create 不会覆盖已有文件，lib/ 和 test/ 保持不变。
set -euo pipefail
cd "$(dirname "$0")/.."

ORG="${ORG:-com.example}"

flutter create . --platforms=ios,android --org "$ORG" --project-name bt_remote

# Android 8.0 = API 26
for f in android/app/build.gradle.kts android/app/build.gradle; do
  [ -f "$f" ] || continue
  perl -pi -e 's/minSdk\s*=\s*flutter\.minSdkVersion/minSdk = 26/; s/minSdkVersion\s+flutter\.minSdkVersion/minSdkVersion 26/' "$f"
  grep -nE 'minSdk' "$f" || true
done

# iOS 13
if [ -f ios/Podfile ]; then
  perl -pi -e "s/^#?\s*platform :ios, .*/platform :ios, '13.0'/" ios/Podfile
fi
perl -pi -e 's/IPHONEOS_DEPLOYMENT_TARGET = [0-9.]+;/IPHONEOS_DEPLOYMENT_TARGET = 13.0;/g' ios/Runner.xcodeproj/project.pbxproj

flutter pub get
echo "完成。运行：flutter run"
