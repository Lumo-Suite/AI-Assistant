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
