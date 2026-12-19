# Security Policy / 安全策略

## Reporting a Vulnerability

If you discover a security or privacy vulnerability in PeriodIQ (for example, an unintended data leak, local vault/lock bypass, platform channel exposure, or local storage exposure), **please do not open a public GitHub Issue**.

Instead, report it privately via email:

- **Contact**: `aaaj6719@gmail.com`
- **Subject**: `[PeriodIQ Security] <brief description>`

Please include steps to reproduce, affected platform (Windows or Android), and any relevant proof-of-concept details. You will receive an acknowledgement as soon as possible.

## Security Guarantees Verified in Every Build

- **Privacy Gate v2**: Every build runs automated privacy checks to ensure zero `*.db`, `*.sqlite*`, `*.bak`, or backup JSON files enter build artifacts, and zero network or telemetry dependencies are present.
- **Android Release Hardening**: Android release builds declare **no `android.permission.INTERNET`**, lock **`android:allowBackup="false"`**, enforce **`isDebuggable = false`**, and fail closed if release signing credentials are missing.
- **Windows Native Isolation**: Windows builds ship as a native offline Flutter executable with zero local HTTP server and zero network plugins.
