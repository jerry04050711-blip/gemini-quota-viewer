# Gemini Quota Monitor (Gemini 額度監控框)

**Language / 語言**: [繁體中文](README.md) | English

A native macOS menu bar and floating widget for displaying remaining quota percentages, reset countdowns, and report freshness for Gemini (5-hour / weekly) as well as Claude and GPT model pools. This is a **read-only source edition** that only reads a local text report prepared by the user. It makes no network calls, performs no account sign-in, executes no external commands, and never writes back to local files.

> **UI Language Note**: All on-screen labels, menu items, VoiceOver announcements, and expected report headers are currently in Traditional Chinese (`zh_TW`).

## Purpose and Scope

- **Dual-Mode Floating Window**: Expanded view (340 pt wide) shows dual circular gauges for Gemini 5-hour and weekly pools, compact progress bars for Claude & GPT pools, last-updated time, and status badges. Switch to a compact mini bar (268 pt wide, menu shortcut `⌘M`) with smooth top-right anchored resizing.
- **Live Menu Bar Summary**: Displays `5h <rem>% · 週 <rem>%  <countdown>` directly in the macOS menu bar, automatically marking reports 25 minutes or older with `⚠︎` and a stale indicator.
- **Periodic Reload & Countdown**: Automatically re-reads the report file every 30 seconds in the background and ticks countdowns every second. Trigger an immediate reload via the button or `⌘R`. Compact/expanded state is kept in memory for the current run only.
- **Accessibility & Visual Adaptation**: Respects macOS light/dark appearance, Reduce Motion, Reduce Transparency, and Increase Contrast settings, with VoiceOver summaries.
- **Out of Scope**:
  - No network requests, no external CLI or script invocation, and no direct API queries to any AI provider.
  - No account sign-in, account switching, credential access, or automatic report generation—users must generate the report separately through their own trusted workflow.
  - No signed or notarized prebuilt binary, and not distributed on the Mac App Store.

## Compatibility

- **Operating System**: macOS 14.0 or later.
- **Toolchain**: Xcode command-line toolchain (`xcrun`, `swiftc`, `swift-frontend`, `plutil`, and macOS SDK).
- **Verified Environment**: macOS 27.2.1, arm64, Swift 6.3, macOS SDK 26.4. Other macOS versions, Swift versions, and Intel (`x86_64`) builds have not been tested.

## Project Structure

```text
gemini-quota-viewer/
├── Sources/
│   ├── Models.swift        # Hardened file reader, report parser, monotonicity checks, menu labels
│   └── App.swift           # NSApplicationDelegate, menu bar item, and SwiftUI floating panel
├── Tests/
│   └── LogicTests.swift    # Offline logic and security boundary tests
├── Resources/
│   └── Info.plist          # macOS App Bundle metadata (LSUIElement background accessory)
├── examples/
│   └── sample-usage.txt    # Synthetic quota report fixture (fixed to year 2000)
├── build.sh                # Unsigned build script producing dist/Gemini Quota Monitor.app
├── test.sh                 # Swift typecheck and multi-timezone offline test runner
└── LICENSE                 # MIT License
```

## Installation, Testing, and Building

No prebuilt installer is provided. Run offline tests and build the app bundle inside an isolated temporary working directory from the repository root:

```bash
(
    set -eu
    umask 077
    src="$PWD"
    work="$(mktemp -d "${TMPDIR:-/tmp}/quota-demo.XXXXXXXX")"
    cd "$work"
    export HOME="$PWD" CFFIXED_USER_HOME="$PWD" TMPDIR="$PWD/"
    /bin/bash "$src/test.sh"
    /bin/bash "$src/build.sh"
)
```

### Expected Results

- `test.sh` runs:
  1. `Typechecking all Swift sources...` against `Sources/Models.swift` and `Sources/App.swift`.
  2. `Running offline tests...` across two timezones (`UTC` and `America/New_York`) using synthetic fixtures covering valid, older, malformed, binary, oversized, symlink, FIFO pipe, and directory inputs, as well as intentionally invalid legacy config files and environment variables (none of which are executed).
  3. SHA-256 verification (`shasum -a 256 -c before.sha256`) confirming read-only test fixtures remain unchanged, ending with `Read-only fixtures unchanged`.
- `build.sh` creates `dist/Gemini Quota Monitor.app` in the current working directory (copying `Resources/Info.plist` to `Contents/Info.plist` and `LICENSE` to `Contents/Resources/LICENSE`) and prints `Built unsigned app in dist`. If `dist` already exists (even as an empty directory or dangling symlink), the script exits with code `2` without overwriting anything.

> **Unsigned Build Notice**: `dist/Gemini Quota Monitor.app` is built for the local architecture only, without code signing or Apple notarization, and is intended for verifying compilation. macOS (especially Apple Silicon) may block unsigned apps from launching. Do not disable system protections (Gatekeeper/SIP); sign the bundle with your own developer certificate if you plan to run it.

## Quick Start and Data Source

### 1. Report File Path and Updates

When running a built app, it reads **only** one fixed path:

```text
~/.config/gemini-quota-monitor/latest.txt
```

- Generate this file via your own trusted local process, preferably using atomic replacement (write to a temporary file in the same directory, then rename) so the app never reads a partial file.
- Recommended permissions: `0700` for the directory and `0600` for `latest.txt`. Back up any existing file before replacing it; never overwrite live data with the sample fixture.
- Keep real reports outside the source repository and never place account identifiers, email addresses, local paths, error logs, or keys inside the report.

### 2. Synthetic Example and Format Rules

See the bundled synthetic fixture [examples/sample-usage.txt](examples/sample-usage.txt):

```text
查詢時間：2000-01-01 00:00:00 UTC
額度池              週期        已用%  剩餘%  重置時間
Gemini 模型         每週額度    50%    50%    2000-01-08 00:00:00 UTC
Gemini 模型         5 小時額度  25%    75%    2000-01-01 05:00:00 UTC
Claude 與 GPT 模型  每週額度    10%    90%    2000-01-08 00:00:00 UTC
Claude 與 GPT 模型  5 小時額度  0%     100%   尚未觸發倒數
```

- The timestamp is intentionally pinned to `2000-01-01`; loading it today will immediately show the stale indicator (`⚠︎`) as expected.
- **Structure**: UTF-8 plain text with 3 to 6 lines—line 1 prefixed with `查詢時間：`, line 2 containing the exact 5-column header (`額度池`, `週期`, `已用%`, `剩餘%`, `重置時間`), and lines 3–6 containing 1 to 4 entries. Columns must be separated by **two or more spaces or a Tab**.
- **Values**:
  - Allowed pools: `Gemini 模型`, `Claude 與 GPT 模型`. Allowed periods: `5 小時額度`, `每週額度`. Each pool + period pair may appear at most once.
  - Used and remaining percentages must be integers from `0%` to `100%` summing to `100`.
- **Timestamps & Timezones**:
  - `yyyy-MM-dd HH:mm:ss UTC` is recommended for both query and reset timestamps.
  - For backward compatibility, `CST` is fixed to `UTC+08:00`, and an omitted timezone on the query timestamp defaults to `UTC+08:00`. All other timezone abbreviations are rejected.
  - Reset timestamps must include a timezone (`UTC` or `CST`), may omit seconds (`yyyy-MM-dd HH:mm`), and must not precede the query timestamp.
  - When unused (`0%` used), the reset column may be `尚未觸發倒數`.
  - Displayed times are rendered in the system's local timezone; countdowns are computed from the actual time difference.

## Security Notes and Limitations

- **No Sign-In & No External Commands**: The app ignores legacy sidecar files (`config.json`, `account.txt`, `error.log`) and legacy environment variables (`GEMINI_QUOTA_FILE`, `GEMINI_QUOTA_CONFIG`, `GEMINI_QUOTA_QUERY_CMD`, etc.). It performs zero network calls, zero subprocess invocations, and zero file writes.
- **Hardened File Reading**: Opens each path component from `$HOME` with `O_NOFOLLOW` to reject symlinks, directories, FIFOs, and special files. Only regular files owned by the current effective user (`geteuid()`), not writable by group or others (`mode & 0o022 == 0`), with a single hard link (`st_nlink == 1`), and sized between 1 and 65,536 bytes (64 KiB) are accepted. Files modified mid-read are rejected. Reads exceeding 5 seconds report a failure and wait for the in-flight read to return before accepting another reload. Use local storage rather than network mounts.
- **Anti-Rollback & Safe Error Handling**: Only the latest accepted snapshot is kept in memory for the current run. Older timestamps, same-second conflicting values, future timestamps, missing files, or parse errors hide previous numbers and show a fixed status message until an identical or newer valid report is read. Timestamps are not persisted across app restarts.
- **No Privacy Masking**:
  - The floating panel joins all Spaces and full-screen auxiliary spaces and has **no built-in privacy mask or blur mode**.
  - Quota percentages and countdowns remain visible in the menu bar, tooltips, VoiceOver speech, and screen sharing/recordings.
  - Clicking the window's close button only hides the floating panel to the menu bar while menu bar updates continue. To hide everything completely (e.g., before screen sharing), choose **Quit (`⌘Q`)** from the menu bar.
- **Data Integrity**: The app only parses and renders the text report; accuracy and authenticity of the report content are the responsibility of the producer.

## Troubleshooting

| Status / Symptom | Likely Cause | Suggested Action |
| --- | --- | --- |
| `無法讀取額度檔` (Unable to read file) | Missing file, symlink in path, group/world-writable permissions, hard link count > 1, file > 64 KiB or empty, > 5 s read timeout, or file modified mid-read | Ensure `~/.config/gemini-quota-monitor/latest.txt` is a local regular file with `chmod 600` and updated atomically |
| `額度格式錯誤` (Invalid format) | Invalid UTF-8, line count outside 3–6, single-space column separator, percentages not summing to 100, unsupported timezone, or reset earlier than query time | Compare against [examples/sample-usage.txt](examples/sample-usage.txt) |
| `已拒絕較舊報表` (Older report rejected) | Report timestamp is earlier than the last accepted report in this run | Ensure your producer is not writing stale data; provide a newer report |
| `同時間資料衝突` (Same-timestamp conflict) | Same query timestamp as last accepted report but with different quota values | Update the query timestamp whenever quota numbers change |
| `報表時間超前` (Future timestamp) | Query timestamp is ahead of the system clock | Check the system clock and producer timezone (prefer `UTC`) |
| `⚠︎` and stale indicator in menu bar | Report is 25 minutes old or older | Verify your external report-generation workflow is running |
| `build.sh` exits with code `2` | `dist` already exists in the current working directory | Preserve any existing directory and run the build from a fresh empty working directory |

## License

This project is licensed under the [MIT License](LICENSE).

Retain the copyright and license notice in any copies or modifications (`build.sh` copies `LICENSE` into `Contents/Resources/LICENSE`). The UI uses only native macOS system colors and SF Symbols, with no bundled third-party assets. Product and model names are referenced solely to describe compatible report fields; this is an independent tool and is not endorsed by any respective brand owner.
