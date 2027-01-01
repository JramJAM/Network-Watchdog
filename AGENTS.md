# JAM Network Watchdog

Use the current global AGENTS.md for task scope, preservation, development,
accessibility, validation, private checkpoints and release safeguards. For a
read-only review, skip all synchronization and Git changes.

## Application and safety

- Use this checkout only. Never import other Watchdog histories or installed
  copies. Keep both batch launchers, Git files, these instructions and the
  public README at the root. Follow [the contributor guide](CONTRIBUTING.md).
  Use `src/` for Settings and theme code, `tests/` for isolated checks,
  `tools/` for build and capture scripts and `docs/` for guides and screenshots.
  Preserve `.githooks/`, `tools/Sync-Project.ps1` and `tools/linux_privacy.py`
  at their verified paths. Keep generated folders and ZIPs under ignored `dist/`.
- `JAM Network Watchdog.bat` is a self-contained Windows Startup launcher.
  Its embedded PowerShell supervisor, worker and marked configuration block
  are authoritative. Keep batch files CRLF. `JAM Network Watchdog Settings.bat`
  starts `src/watchdog-settings.ps1` with Windows PowerShell 5.1 STA. It reads
  that block and loads the Windows Forms theme scripts and C# helper at runtime.
  Keep the Settings palette button immediately left of the top-right
  sun/moon button. Preserve System Default, the Windows light and dark
  control and user-imported themes in order. Keep Add/Remove Themes to
  the left of Done. Store imported themes only in the local profile.
  Follow the contributor guide for import and removal checks.
  Switch Watchdog only. Returning to the current Windows app mode resumes
  automatic updates. Windows contrast themes take priority.
- Never launch normal monitoring for development tests. Closing its window
  can trigger live actions. Use [the isolated checks](tests/README.md)
  including Smoke, the monitor and editor tests, Privacy and Sync. Use only
  loopback or simulations and disposable profiles. Never change actual
  Startup files, lock the PC, end apps, interrupt monitoring or request a
  real shutdown. Never assume an older launcher supports `--check`.
- Keep personal data in `%LOCALAPPDATA%\NetworkWatchdog`. New profiles
  use loopback, no required hosts, no apps and dry run. Never print or track
  real hosts, selected process names, legacy group IDs, logs or settings,
  even in tests. Review for values from other machines. Only add screenshots
  after visual and metadata inspection. Pin each reviewed relative path and
  `git hash-object` ID in the privacy hook, retaining historical pairs.
- Support Windows and Linux from the same reviewed commit.
  Prefer GitHub Actions for routine Linux builds, tests and packaging
  only when the repository is verified public and the entire job is
  verified free on standard GitHub-hosted runners. Never run jobs for
  private, internal or unknown visibility. Exclude potentially billable
  features and storage.
  Run targeted local checks for changes and any coverage missing from CI.
  Use local Linux or WSL 2 when eligible automation is unavailable or a
  desktop check needs it. Avoid repeating successful automated checks.
- The Windows package has an approved exception to the two-item portable layout.
  Both the staged folder and the extracted ZIP must have exactly three
  entries at the application root, `JAM Network Watchdog.bat`, `settings.bat`
  and `app/`. Preserve that exact case. Keep `JAM Network Watchdog Settings.bat`
  in the checkout and package its unchanged bytes as `settings.bat`. It opens
  `app/watchdog-settings.ps1` directly. Ship no second Settings launcher.
- See [portable builds and release recovery](docs/Releases.md).
  Packaging requires no separate compiler installation. Publishing requires
  an explicit release request. Preserve legacy tags and unrelated assets.

## Authorized development sync

The owner authorizes automatic sync of completed, reviewed Codex work on
`main` to the **JramJAM/Network-Watchdog** project unless local-only
work is requested. Never publish unrelated changes, manual commits, drafts,
checkpoints, other branches, tags, releases or visibility changes in this flow.

On Windows use the following procedure. On Linux use the shared Linux workflow below.

1. Inspect `git status --short --branch -uall`, the index, upstream and both
   origin URLs. Expect `main` tracking `origin/main` and only
   `https://github.com/JramJAM/Network-Watchdog.git` or its SSH equivalent.
   Verify `gh auth status` and `gh api --hostname github.com repos/JramJAM/Network-Watchdog`
   for JramJAM, personal ownership, ID `1493947919` and default branch `main`.
   Accept either public or private visibility when GitHub's private flag agrees.
   Apply the same privacy checks in both cases. Stop for unexpected identity, branch or Git operations.
2. Review both hooks and `check-privacy.ps1` under `.githooks`. On a new clone or when upgrading from `data/.githooks`,
   enable them with `git config --local core.hooksPath .githooks`.
   Preserve custom hooks. Set local `pull.ff` to `only`, `push.default` to
   `simple` and commit as JramJAM using the GitHub noreply identity in the hook.
3. Before edits and again after validation and commit, run the following
   from the project root. With no arguments the helper only fetches the
   linked branch and safely fast-forwards a clean checkout. Check the
   instructions and hooks again after an update. Preserve all local work.

   ```powershell
   powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File .\tools\Sync-Project.ps1
   ```

4. Check `git ls-files -ci --exclude-standard`, review every candidate before
   staging, inspect the actual staged diff and run `git diff --cached --check`
   before committing. After the final fetch inspect every outgoing commit,
   message, identity, full diff and snapshot privately, including pending
   retries. Check the verified URLs and hooks again.

   ```powershell
   $base, $tip = git rev-parse origin/main HEAD
   powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File .\.githooks\check-privacy.ps1 -Range "$base..$tip"
   ```

5. Only after a successful check and full review, publish the exact IDs.

   ```powershell
   powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File .\tools\Sync-Project.ps1 -ReviewedBase $base -ReviewedHead $tip
   ```

   Verify local, tracking and GitHub IDs and report status. Retain local
   commits offline. Stop and reassess a changed range, failed check, unsafe
   history or divergence. Never bypass hooks, force a branch or rewrite history.

## Git synchronization from a Linux checkout

For the owner's linked Linux checkout, run these steps automatically on authorized development and synchronization tasks. Skip them for read-only requests. Use the existing Windows procedure on Windows.

Linux privacy policy (one JSON line for the owner helper)

```json
{"repository":"Network-Watchdog","id":1493947919,"branch":"main","scanner":"tools/linux_privacy.py","sha256":"0f2bcfdf8bc87aacc966534ffa31a2ca548bf9cb4f9fbbe7952407cc166aa5a5","mode":"message"}
```

Set `helper="${CODEX_HOME:-$HOME/.codex}/shared/project_sync.py"`. Before first use or a policy change, independently verify the destination, scanner, mode and SHA-256 against reviewed history. During migration compare with the previous trusted pin. After review run `python3 -I -B "$helper" --approve-policy DIGEST` with the SHA-256 of the exact JSON line without its newline. Never approve based solely on checkout contents. Keep approvals outside this repository on each computer. Changes to this scanner require an updated policy here and a fresh local review. Preserve existing hooks throughout migration.

1. From the project root, check status, current branch, upstream and origin URLs. Run `python3 -I -B "$helper"` before editing. It verifies the repository, fetches, fast-forwards when safe and installs or verifies the reviewed local hooks. Preserve custom hooks. Stop on conflicts or an unrecognized scanner.
2. Review staged files and identities, test affected behavior, then commit only the task. Run the helper again. After the privacy checks pass, inspect every outgoing commit, message, file and binary in the reported range. Check for private data known only on other computers. Keep profiles local.
3. For the exact reviewed range run `python3 -I -B "$helper" --publish BASE TIP` with the two full commit IDs. Verify the shared branch matches GitHub. Never force, skip protection or publish unrelated work. Keep local commits pending if access, validation or review fails.

Run `python3 -I -B tests/test_linux_privacy.py -v` for privacy changes. The scanner checks NetworkWatchdog in XDG configuration and data directories, plus LOCALAPPDATA when present. Keep screenshot approvals and safe defaults consistent across both guards.
