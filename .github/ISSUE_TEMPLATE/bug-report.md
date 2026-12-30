---
name: Bug Report
about: Report a bug or setup issue with project-bo4-linux
title: ''
labels: ''
assignees: ''

---

Before opening an issue, please run repair and diagnostics once:

```bash
./scripts/Setup.sh --repair
./scripts/Setup.sh --diagnostics
```

---

### Description
<!-- What happened and what you expected instead -->

### Steps to reproduce
1. 
2. 
3. 

### Where did it fail?
- [ ] `[1]` Install / Fresh Setup (`--install`)
- [ ] `[2]` Repair Prefix and Runtimes (`--repair`)
- [ ] `[3]` Re-Install / Wipe Prefix (`--reinstall`)
- [ ] `[4]` Change / Update Proton (`--proton`)
- [ ] `[5]` Regenerate Launcher and INFO (`--finish`)
- [ ] `[6]` Diagnostics and Logs (`--diagnostics`)
- [ ] Launching or in-game (`start-bo4.sh` or Shield Launcher)

### System info
- Script version: vX.x.x
- Distro and kernel (`uname -r`): 
- GPU and driver (`lspci -k | grep -A 3 -E '(VGA|3D)'` / `vulkaninfo --summary | head -n 25`): 
- Proton build (e.g. `GE-Proton11-20`, `proton-cachyos-slr`, `Proton - Experimental`): 
- Runner (`umu-run --version` or Wine fallback): 
- Optional flags (`BO4_WV2_WIN7=1` or `BO4_NO_NTSYNC=1`, if any): 

### Logs / terminal output
<!-- Attach or paste the relevant files (remove personal paths or usernames if you prefer):
- Terminal output where the error occurred (plus `./scripts/Setup.sh --diagnostics`)
- `~/.cache/project-bo4-runtimes/project_bo4_setup.log`
- `<prefix>/drive_c/ProgramData/Microsoft/EdgeUpdate/Log/MicrosoftEdgeUpdate.log` (if WebView2 failed)
- `project-bo4.log` and `shield_launcher.log` (in your Call of Duty Black Ops 4 folder)
- `scripts/config.json` (if present) -->
