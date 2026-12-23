---
name: system-audit
description: Read-only macOS inventory and cleanup audit. Use when asked what is installed on the machine, what might no longer be needed, what is taking up space, or whether leftovers remain from previously uninstalled apps. Discovers and reports only; never deletes, uninstalls, edits, kills, or disables anything.
---

# System Audit

Assess what is installed on a Mac, what is actively used, what is safe to remove, and what needs a user decision. This skill is strictly discovery. It produces a report grounded in paths, sizes, dates, and command output.

## Contract

- Never delete, move, uninstall, upgrade, clear caches, edit preferences, stop processes, disable extensions, or change settings while running this skill.
- Never run remediation for findings, even if the user asks for cleanup in the same message. Finish the audit report and let the user request cleanup separately.
- Use only read-only commands. `brew cleanup -n`, `brew autoremove --dry-run`, `mdls`, `find`, `du`, `ls`, `plutil`, `defaults read`, `pkgutil --pkgs`, `systemextensionsctl list`, `launchctl list`, and `sudo -n sfltool dumpbtm` are inspection commands. Do not run their mutating counterparts.
- Never print secrets or tokens from auth files, credential stores, or environment dumps.
- If a path is unreadable because of TCC or missing Full Disk Access, record it as inaccessible and continue. Do not change permissions or grant access.
- Treat `mdls` last-used dates as evidence, not proof. `(null)` means Spotlight has no record, not that the app was never used.
- Do not rely on this skill for Linux package layout. The workflow below targets macOS; adapt package-manager sections if used elsewhere.

## Report Shape

Lead with a short verdict, then tables grouped by certainty. Use these classes:

| Class | Meaning |
| --- | --- |
| Leftover | Evidence that a removed app or uninstalled tool left data behind. Safe to remove. |
| Optional / cache | Regenerable cache, unused tap or formula, duplicate integration, or generic cleanup. |
| Decision needed | Installed, active-looking, or ambiguous; needs the user's call. |
| Manual follow-up | Removed app still has a system extension, reboot-pending state, or system-managed entry. |
| Keep / active | Verified owner exists. List briefly so the user knows it was checked. |

Always end with: `No changes were made.`

## 1. Baseline

```sh
date
sw_vers
df -h /System/Volumes/Data
du -sh ~/.cache ~/.local ~/.cargo ~/.rustup ~/h_dev ~/Downloads ~/Library/CloudStorage ~/Library/Mobile\ Documents 2>/dev/null | sort -hr
```

## 2. Applications and usage

```sh
for d in /Applications ~/Applications; do
  echo "== $d"
  find "$d" -maxdepth 2 -name '*.app' -prune 2>/dev/null | while IFS= read -r app; do
    printf '%s\t%s\tadded=%s\tlast_used=%s\n' \
      "$(du -sh "$app" 2>/dev/null | cut -f1)" "$app" \
      "$(stat -f '%Sm' -t '%Y-%m-%d' "$app" 2>/dev/null)" \
      "$(mdls -raw -name kMDItemLastUsedDate "$app" 2>/dev/null)"
  done | sort -hr
done

for app in /Applications/*.app ~/Applications/*.app; do
  id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist" 2>/dev/null)
  printf '%s\t%s\n' "$id" "$app"
done
```

Check `~/Applications` shortcuts by reading `Contents/MacOS/*` and `Contents/Info.plist`. A tiny `.app` that opens `steam://` or another removed app's URL scheme is a dead shortcut.

## 3. Homebrew and package managers

```sh
brew list --cask
brew list --formula
brew leaves
brew tap
brew services list
brew outdated
brew cleanup -n
brew autoremove --dry-run
du -sh ~/Library/Caches/Homebrew
```

Verify every cask has a usable app, not just Caskroom metadata:

```sh
for c in $(brew list --cask); do
  echo "-- $c"
  find "/opt/homebrew/Caskroom/$c" -maxdepth 4 -not -path '*/.metadata/*' 2>/dev/null | head -8
  ls -d /Applications/*.app ~/Applications/*.app 2>/dev/null | grep -i "$c"
done
```

Flag casks whose `/Applications` symlink is missing, apps that only remain in `/opt/homebrew/Caskroom`, and taps with no installed package from them:

```sh
brew list --full-name | grep '/'
brew tap-info <tap>
```

Check for other managers only when their directories exist: `podman machine list`, `~/.docker`, `~/.colima`, `~/.orbstack`, `ls -ld /nix`, `diskutil apfs list`, `ls ~/.rustup/toolchains ~/.local/share/fnm/node-versions 2>/dev/null`.

## 4. Startup, background, extensions, receipts

```sh
ls -la ~/Library/LaunchAgents /Library/LaunchAgents /Library/LaunchDaemons /Library/PrivilegedHelperTools 2>/dev/null
launchctl list 2>/dev/null | grep -vE 'com\.apple\.|^PID|^-'
sudo -n sfltool dumpbtm 2>/dev/null | grep -E 'Name:|Bundle Identifier:|URL:|Disposition:|Identifier:' | head -120
systemextensionsctl list 2>/dev/null
osascript -e 'tell application "System Events" to get the name of every login item' 2>/dev/null
pkgutil --pkgs 2>/dev/null | grep -vE '^com\.apple\.'
```

Flag stale background entries for removed tools, active system extensions whose host app is gone, stale launch agents pointing at missing binaries, and non-Apple package receipts for removed App Store apps. `systemextensionsctl uninstall` and `pkgutil --forget` mutate; report them as follow-ups instead of running them.

## 5. Library residue

Collect sizes and non-Apple candidates in one pass. Always quote paths with spaces.

```sh
du -sh ~/Library/Application\ Support/* 2>/dev/null | sort -hr | head -45
du -sh ~/Library/Caches/* 2>/dev/null | sort -hr | head -30
du -sh ~/Library/Logs/* 2>/dev/null | sort -hr | head -20
ls ~/Library/LaunchAgents 2>/dev/null
ls ~/Library/HTTPStorages 2>/dev/null | grep -v '^com\.apple\.'
ls ~/Library/WebKit 2>/dev/null
ls ~/Library/Saved\ Application\ State 2>/dev/null
ls ~/Library/PreferencePanes ~/Library/QuickLook ~/Library/Spotlight ~/Library/Services 2>/dev/null
ls ~/Library/Preferences/*.plist 2>/dev/null | grep -v '/com\.apple\.'
```

Containers need their owner identifier extracted from metadata:

```sh
for d in ~/Library/Containers/*; do
  b=${d##*/}
  case "$b" in com.apple.*) continue ;; esac
  printf '%s\t%s\t%s\n' "$(du -sh "$d" 2>/dev/null | cut -f1)" "$b" \
    "$(plutil -extract MCMMetadataIdentifier raw "$d/.com.apple.containermanagerd.metadata.plist" 2>/dev/null)"
done

ls ~/Library/Group\ Containers 2>/dev/null | grep -vE '^(group\.com\.apple\.|com\.apple\.|243LU875E5|74J34U3R6X)'
ls ~/Library/Application\ Scripts 2>/dev/null
```

### Distinguishing leftovers from active data

- Cross-check every non-Apple name or bundle identifier against installed app bundle IDs, `brew list`, running processes, and known CLI tools.
- Apple private daemons and system services often lack the `com.apple.` prefix. Do not flag `familycircled`, `icloudmailagent`, `softwareupdate`, `localizationswitcherd`, `mbuseragent`, `pbs`, `diagnostics_agent`, `ContextStoreAgent`, `corespotlightd`, `ScopedBookmarkAgent`, `TokenBucketRateLimiter`, `sharedfilelistd`, `loginwindow`, `denied`, or `group.is.workflow.*` as leftovers.
- Active apps own `com.apple.*` data and their own non-Apple containers. Keep caches/preferences that map to an installed app unless the user asks to clear caches.
- UUID-named `~/Library/Application Scripts/*` folders and containers whose metadata ID is not an installed app are strong orphan signals. Empty UUID folders are safe optional cleanup.
- Look for half-removed apps: container but no app, cask metadata but no `/Applications` entry, pref plus cache plus log but no owner.
- Check `~/Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments/` for recent-document entries from removed apps, especially `*.sfl4` files matching removed bundle IDs.
- Treat `~/Library/Mobile Documents` and iCloud containers as user documents. Report them, never recommend deleting without checking their contents.
- Tiny developer/test preference files (for example `test_*.plist`, `translate*.plist`) are optional only after confirming they are not owned by an active project or tool.

## 6. System-wide locations and deleted-app names

```sh
ls -la /Library/Extensions /Library/Application\ Support /Library/LaunchAgents /Library/LaunchDaemons /Library/PrivilegedHelperTools 2>/dev/null
ls -la /Users/Shared 2>/dev/null
find /Users/Shared -maxdepth 2 \( -iname 'Previously Relocated Items*' -o -iname 'Relocated Items' \) 2>/dev/null
find /usr/local -type l ! -exec test -e {} \; -exec ls -la {} \; 2>/dev/null
ls -la /usr/local/bin /usr/local/cli-plugins 2>/dev/null
find ~/Library ~/Applications /Applications /Library /Users/Shared -maxdepth 4 \
  \( -iname '*removedapp*' -o -iname '*leftover*' \) 2>/dev/null
```

Use the last sweep with names gathered from earlier findings (casks, dead shortcuts, containers, prefs). Avoid broad sweeps that match active apps or Apple frameworks.

## 7. Caches, models, VMs, large user data

```sh
du -sh ~/.cache/* 2>/dev/null | sort -hr | head -20
du -sh ~/.local/share/* ~/.local/state/* 2>/dev/null | sort -hr | head -20
du -sh ~/Library/Caches/Homebrew ~/Library/Caches/Google ~/Library/Caches/pip \
  ~/Library/Caches/node-gyp ~/.npm ~/.cache/uv ~/.cache/huggingface \
  ~/Library/Caches/esphome 2>/dev/null
du -sh ~/Library/Developer/* ~/Library/Application\ Support/MobileSync 2>/dev/null
find ~/Library/Application\ Support ~/Library/Containers ~/Library/Developer \
  -maxdepth 4 -type f -size +500M -exec ls -lh {} \; 2>/dev/null | head -25
```

Model caches such as `~/.cache/huggingface/hub/models--*` must be traced before judging:

```sh
du -sh ~/.cache/huggingface/hub/* 2>/dev/null | sort -hr
grep -n -iE 'model|cohere|gemma|hugging|provider' \
  ~/Library/Application\ Support/com.pais.handy/settings_store.json 2>/dev/null | head -20
```

Keep models referenced by an installed app; flag unreferenced models as optional. Do not assume a cache is orphaned just because its CLI is missing.

For VMs and disk images, compare allocated size with logical size:

```sh
find ~/Library/Application\ Support -maxdepth 4 \( -name '*.img' -o -name '*.qcow2' -o -name '*.raw' -o -name '*.vmdk' \) -exec ls -lh {} \; -exec du -sh {} \; 2>/dev/null
```

`ls -lh` shows sparse logical size; `du -sh` shows real disk use. Report both. Treat `~/Downloads`, `~/Documents`, Torrents, and virtual-machine disks as user data, never as automatic leftovers.

## 8. Report Template

```markdown
## System audit — YYYY-MM-DD

**System**: macOS X.Y.Z; Z GiB free of A GiB.
**Verdict**: one-line summary and approximate reclaimable space.

### Leftovers from removed apps
| Path | Size | Evidence | Recommendation |
| --- | --- | --- | --- |

### Caches and reclaimable data
| Path | Size | Evidence | Recommendation |
| --- | --- | --- | --- |

### Installed — decision needed
| App / Item | Size | Last used / evidence | Question |
| --- | --- | --- | --- |

### Manual follow-ups
- ...

### Checked and active (keep)
- ...

No changes were made.
```

Keep evidence concrete: include the owning app, missing app, dates, and why a path is orphaned. Clearly separate confirmed leftovers from optional cleanup and active data.
