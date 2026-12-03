# 2027 update (upstream v2027.0.0-alpha10)

Branch `2027-alpha10` = our fork (`pitcherLines`) + upstream Elastic tag
`v2027.0.0-alpha10` (released 2026-10-27). 27 upstream commits came in.

> **Requires Flutter 3.47.7** (Dart 3.13). Older Flutter versions can no longer
> build this branch. To match upstream CI, pin your SDK:
> `cd <flutter dir>; git fetch --tags; git checkout -B stable 3.47.7; flutter --version`

## New features

| Feature | What it does |
| --- | --- |
| **WebRTC camera streams (WHEP)** | Camera Stream widgets can play WebRTC streams as well as MJPEG, for lower latency. |
| **"Cameras" tab in Add Widget** | Cameras have their own tab in the Add Widget dialog, with a search box. |
| **Field widget: coordinate system** | New setting for the field origin (e.g. center-origin, used by FTC / 2027). |
| **Field widget: field chooser** | New picker for the field image. |
| **Field widget: show robot outside widget** | Option to keep drawing the robot when it leaves the field image area. |
| **FTC field images** | Into the Deep (2024-25), Decode (2025-26), Biobuzz (2026-27). FRC images moved to `assets/fields/frc/`. |
| **Dropdown Chooser** | "ComboBox Chooser" renamed to **Dropdown Chooser**. |
| **Driver Station Info** | "FMS Info" widget renamed to **Driver Station Info** (`DSInfo`) and updated for the 2027 FMS data format. |

## 2027 robot / control system

- **SystemCore support** (the 2027 controller that replaces the roboRIO).
- **2027 FMS Info changes** (see Driver Station Info above).
- **2027 Telemetry API** support.
- **Elasticlib updated for 2027** (`elasticlib/Elastic.java`, `elasticlib.cpp/.h`).
  Copy the new files into robot code if you use Elastic notifications.
- The SystemCore web-hosted dashboard now serves on **port 5803**. This does **not**
  change the NetworkTables connection: the dashboard still connects to robot code
  and simulation the same way as before.

## Works better / fixes

- **Faster NetworkTables client**, which helps big dashboards with many topics.
- **NT structs:** bitfields inside structs now decode correctly.
- **Choosers:** Dropdown and Split Button choosers keep publishing after switching between them.
- **Notifications:** robot and Elastic notifications now stack instead of overlapping.
- **List layouts:** consistent minimum size.
- Upgraded to **Flutter 3.47**.
- CI and build cleanup, an auto-update workflow for the WPILib installer, and doc link fixes.

## Backwards compatibility

Old saved layouts still load. The old names are kept as aliases:

| Old name | New widget |
| --- | --- |
| `ComboBox Chooser`, `String Chooser` | Dropdown Chooser |
| `FMSInfo`, `DriverStation` | Driver Station Info |

## Our fork's widgets after the merge

- **Pitcher** and **Coral Level Chooser** are still registered.
  Coral Level Chooser can be switched with Dropdown / Split Button choosers as before.
- `field_widget.dart` now uses upstream's split version (`field_widget/` folder).
  An earlier merge had left the old single-file version in place. None of our team's
  changes were in that file.
- `field3075_widget.dart` and `reef.dart` are unchanged. They aren't registered as widgets.
