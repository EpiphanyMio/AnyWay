# Languages

Choose System, English or 简体中文 in Settings and restart AnyWay. The manual preference takes precedence. System uses Simplified Chinese for a Chinese system language and English otherwise. Device permission prompts and both Android companions use the OS language. OS diagnostic text and provider data may keep their original language.

The shared UTF-8 catalog is in `mac/Sources/AnyWay/Resources/Localizations.json`. SwiftPM, the Mac app, Xcode and the frozen Windows app include it as a resource. Each key is the Chinese fallback. Values use indexed substitutions like `{0}` and count choices like `[0|point|points]`. Substitutions never re-evaluate user data. Keep device IDs, imported names, field keys, CLI events and error codes unchanged. WGS-84 coordinates and JSON use a decimal point in both languages.

在设置中选择跟随系统、English 或简体中文，重启应用后生效。系统权限提示和两款 Android 伴侣应用跟随设备语言。坐标与 JSON 使用小数点，设备标识、用户命名和错误码保持原样。
