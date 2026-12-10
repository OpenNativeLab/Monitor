# Frequently asked questions

[简体中文](FAQ_CN.md) · [Install](INSTALL.md) · [User guide](USER_GUIDE.md)

## Why did macOS block the DMG?

The downloaded app has a local Ad Hoc signature and no Apple notarization. Follow the [official per-app guidance in the install guide](INSTALL.md#gatekeeper-and-the-per-app-exception) or build locally from reviewed source.

## Which Macs work?

The Release is arm64, targets macOS 13 or later and was checked on base Apple M4. Other Apple Silicon models may provide fewer verified hardware readings. Intel Macs are outside this distribution.

## Why do some sensors show “Unavailable”?

Hardware metrics depend on the Mac model, driver, macOS release and ability to read the sensor. Unknown and missing readings remain blank or marked unavailable. An SSD with no warning bit is not a complete health assessment.

## Where is my data?

Monitoring history stays in `~/Library/Application Support/com.parkmonitor.app/history.sqlite3`. Matching old and new builds share that database. Installing or removing an app bundle preserves the history and preferences. Normal retention still applies.

## Why does the app run without a Dock icon?

It is a menu bar utility. Click the N icon at the top of the screen to open its panel and the full dashboard.

## Can I switch languages without restarting?

Yes, through **Settings → General → Language**. The app uses English for unsupported system languages and missing translations. macOS-owned dialogs and diagnostics follow the language of macOS.
