# Health Connect 模拟器验证

使用全新的 Android 15 模拟器，时区设为 Asia/Shanghai，并完成 Health Connect 初始设置。独立的 Health QA 测试应用只在硬件名以 `ranchu` 开头且收到 `qa.seed` 操作时写入合成数据。请勿使用日常设备或个人健康库。

在仓库根目录运行以下命令。需要 JDK 17、Android SDK Platform 35、Build Tools 36.0.0 和本机 Android 调试签名。将设备编号改为专用模拟器的实际编号。

```sh
export ANDROID_SERIAL=emulator-5592
sdk="${ANDROID_HOME:?请设置 ANDROID_HOME}"
bt="$sdk/build-tools/36.0.0"
jar="$sdk/platforms/android-35/android.jar"
adb="$sdk/platform-tools/adb"
out="$(mktemp -d)"
mkdir "$out/classes"
javac -source 17 -target 17 -cp "$jar" -d "$out/classes" tests/health/Seed.java
"$bt/d8" --min-api 35 --lib "$jar" --output "$out" "$out"/classes/com/lumosuite/qa/health/*.class
"$bt/aapt2" link -I "$jar" --manifest tests/health/AndroidManifest.xml -o "$out/test.apk"
zip -qj "$out/test.apk" "$out/classes.dex"
"$bt/apksigner" sign --ks "$HOME/.android/debug.keystore" --out "$out/signed.apk" "$out/test.apk"
"$adb" install -g "$out/signed.apk"
"$adb" shell am start -n com.lumosuite.qa.health/.Seed -a qa.seed
```

确认显示 `Inserted 6`。安装助理 APK 时不加 `-g`，从「助理 → 健康趋势」逐项申请权限。

1. 首次允许睡眠后应直接看到前天 60 分钟、昨天 170 分钟和单列的未分期 30 分钟。10 分钟清醒时间不计入。
2. 昨天的步数应为 1850，运动 30 分钟。若系统未提供步数汇总，应标明来源记录。
3. 拒绝体重授权后应提示未获得读取权限。授权后应显示昨天最后一次体重 67.2 kg。
4. 在 Health Connect 撤销助理的步数权限。重新打开助理，拒绝步数授权，确认无旧步数，其他三项仍可读取。
5. 读取睡眠后返回系统桌面，待应用进入后台再打开，确认结果清空。结束后删除专用模拟器和本次临时构建目录。

## 体检报告导入

### iOS

在 macOS 安装 Xcode、iPhone 17 Pro 模拟器运行时、XcodeGen、Flutter 和 Node.js，先在 `mobile` 运行 `flutter pub get`。在仓库根目录执行 `node tests/check-lab-picker.mjs`。脚本新建独立模拟器，用测试应用 LabSamples 将合成报告放进系统文件选择器，结束后删除模拟器和临时工程。

测试覆盖前台直接返回、选择期间切到主屏幕后重新验证成员、错误密码、原件校验及未解锁视图隔离。系统选择器的自动操作支持简体中文和英文界面。正式应用无需启用文件共享。

### Android

使用全新的 Android 15 模拟器，在仓库根目录执行以下命令。将设备编号替换为专用模拟器的实际编号。测试使用独立数据库，无需安装 Health QA 或申请系统健康权限。

```sh
export ANDROID_SERIAL=emulator-5592
adb push tests/health/report-qa.txt /sdcard/Download/report-qa.txt
adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file:///sdcard/Download/report-qa.txt
cd mobile
flutter test -d "$ANDROID_SERIAL" --dart-define=ISOLATED_LAB_PICKER_TEST=true integration_test/lab_picker_test.dart -r expanded
```

系统文件选择器打开后选择下载目录的 `report-qa.txt`。测试检查重新授权、错误密码、固定成员、两项异常结果、原件摘要和未解锁视图。完成后删除临时模拟器。

单栏及双栏图片识别可在 Android 或 iOS 模拟器上单独验证。在 `mobile` 运行 `flutter test -d <设备编号> integration_test/lab_ocr_test.dart -r expanded`。测试绘制合成报告并调用原生 OCR。
