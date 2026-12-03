# How to Report an Issue

Thank you for testing **Project BO4 (Shield Client) — Automated Linux Setup**!
Before opening a new issue, please run `./scripts/Repair_Setup.sh` once to verify your prefix health, runtimes, and game files.

If the problem persists, please open a GitHub Issue and include the details below so it can be reproduced and fixed quickly.

---

## Required Information

1. **System and Environment**
   - **Linux Distribution and Kernel:** (e.g., CachyOS / Arch / Ubuntu 24.04 / Fedora, `uname -r`)
   - **GPU and Driver Version:** (output of `lspci -k | grep -A 3 -E '(VGA|3D)'` and `vulkaninfo --summary | head -n 25`)
   - **Proton Version:** (e.g., `GE-Proton11-16`, `CachyOS-Proton`, etc.)
   - **Runner:** (`umu-run` version via `umu-run --version` or standard Wine)

2. **Which Stage Failed?**
   - [ ] `scripts/Setup.sh` (Stage 1 — System check, paths, or Shield Launcher download)
   - [ ] `scripts/Setup_Forward.sh` (Stage 2 — Runtimes, WebView2, VC++ 2022, or `exe.zip` extraction)
   - [ ] `scripts/Finish_Setup.sh` (Stage 3 — `start-bo4.sh`, `.desktop` entry, or `INFO.md` creation)
   - [ ] `scripts/Repair_Setup.sh` (Prefix diagnostics or recovery)
   - [ ] Launching / In-Game (`start-bo4.sh` / Shield Launcher)

3. **Logs and Terminal Output**
   Please attach or paste the relevant terminal output and logs (remove any personal information if desired):
   - Full terminal output where the error occurred
   - `project-bo4.log` (located in your *Call of Duty Black Ops 4* directory)
   - `shield_launcher.log` (located in your *Call of Duty Black Ops 4* directory)
   - Contents of `scripts/config.json` (if present)

---

## Issue Template (Copy and Paste)

```markdown
### Description of the Problem
<Describe and expected happen happened instead to what you>

### Steps to Reproduce
1. 
2. 
3. 

### System Info
- **Distro:** 
- **GPU:** 
- **Proton Build:** 
- **umu-run / Wine:** 

### Logs / Terminal Output
<Paste and here output, project-bo4.log, shield_launcher.log terminal>
```
