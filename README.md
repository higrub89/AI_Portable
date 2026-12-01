# AI_Portable

Portable, cross-platform local AI inference launcher built on `llamafile` (Cosmopolitan APE) for USB drives (Ventoy / exFAT) and local folders.

> Complete Spanish operations runbook: [MANUAL_DE_USO.md](MANUAL_DE_USO.md)

## Directory Layout

```text
AI_Portable/
├── .ventoyignore                              # Prevents Ventoy boot menu from scanning this directory
├── LICENSE                                    # MIT License (scripts & docs; excludes third-party models)
├── ai.sh                                      # Unified POSIX launcher (Linux / macOS / BSD / Live Rescue)
├── ai.bat                                     # Windows CMD launcher (full parity with ai.sh/ai.ps1)
├── ai.ps1                                     # Windows PowerShell launcher
├── config/
│   ├── defaults.env                           # Shared runtime defaults read by all three launchers
│   └── system_prompts/
│       ├── java_dam.txt                       # Spanish Java/DAM system prompt (single .txt source)
│       └── systems_engineer.txt               # English Systems Engineering prompt (single .txt source)
├── models/
│   ├── README.md                              # Verified Hugging Face SHA-256 & model setup instructions
│   └── Llama-3.2-3B-Instruct-Q4_K_M.llamafile.exe  # (Not in Git) Single APE binary
├── checksums/
│   ├── SHA256SUMS                             # SHA-256 corruption check for core launcher/helper scripts
│   └── MODELS.SHA256                          # SHA-256 corruption check for the expected model binary
├── scripts/
│   ├── verify.sh                              # Integrity, CLI/HTTP smoke test & sandbox cleanup suite
│   └── api_client.sh                          # Dependency-free POSIX curl + awk client
└── tests/
    ├── test_posix.sh                          # Automated POSIX launcher, API & verify tests (mocked)
    └── test_windows.ps1                       # Automated Windows parity tests for ai.ps1 & ai.bat
```

## Quick Start

### Linux / macOS / SystemRescue (bypasses `noexec` mounts & Wine `binfmt_misc`)
```sh
# Start Web UI + OpenAI API on http://127.0.0.1:8080 (no system prompt forced by default)
sh ai.sh

# Start with the Spanish Java/DAM profile or Systems Engineer profile
sh ai.sh server --profile java_dam
sh ai.sh server --profile systems_engineer

# Stage model into RAM (/dev/shm) for fast reloads and safe USB removal
sh ai.sh server --ram --headless

# Interactive terminal chat
sh ai.sh chat --profile java_dam

# Non-interactive CLI pipeline
sh ai.sh cli -p "Explain POSIX select vs epoll" -n 128 --temp 0

# Run verification suite
sh ai.sh verify
```

### Windows 10 / 11 / WinPE
- Double-click `ai.bat` (runs natively in CMD without requiring PowerShell `.ps1` execution permissions, suitable for `MachinePolicy = AllSigned` / WinPE) or run from CMD:
```bat
ai.bat server
ai.bat server --profile java_dam
ai.bat chat --profile java_dam
ai.bat cli -p "Explain chkdsk /f" -n 128 --temp 0
```
- Or from PowerShell (when script execution is permitted/signed):
```powershell
.\ai.ps1 -Mode server
.\ai.ps1 -Mode server -Profile java_dam
```

> **Note on Windows browser auto-open**: `AI_OPEN_BROWSER="auto"` defaults to `--nobrowser` on Windows to avoid `failed to open ... explorer.exe` warnings in `llamafile 0.9.2`. Open `http://127.0.0.1:8080` in your browser, or set `AI_OPEN_BROWSER="1"` in `config/defaults.env`.

## Prompt Profiles (Single `.txt` Source of Truth)

All prompts live as plain `.txt` files in `config/system_prompts/`. By default (`AI_PROFILE="none"`, `AI_SYSTEM_PROMPT=""`), no system prompt is forced.
When a profile (`--profile java_dam`) or custom file (`--prompt path/to/file.txt`) is selected in `server` mode, all three launchers automatically convert the `.txt` file into an ephemeral JSON file (`{"prompt": "..."}`) and delete it on exit.

## OpenAI-Compatible Local API

When running in `server` mode:
- **Endpoint**: `http://127.0.0.1:8080/v1/chat/completions`
- **CLI Client**:
```sh
sh scripts/api_client.sh "Write a POSIX sh trap cleanup example"
```

> **LAN Security Warning (`--lan`)**: `llamafile 0.9.2` does **not** support `--api-key` authentication. Using `--lan` (or `AI_HOST="0.0.0.0"`) exposes the Web UI and HTTP API unauthenticated to your local network. Use only on trusted networks or behind an authenticated reverse proxy.

## Ephemeral Sandbox & Integrity Scope

- **What the ephemeral sandbox (`AI_ZERO_TRACE="1"`) does**: Redirects `HOME`/`XDG_CACHE_HOME` (and `USERPROFILE`/`LOCALAPPDATA` on Windows) to a temporary directory removed on exit, and passes `--log-disable`. `scripts/verify.sh` verifies that no `ai_portable.*` temp directories remain and that `~/.llamafile` was not created.
- **What it does NOT cover**: Browser history, cache, or `localStorage` (`llamacpp_server_local_storage` used by the Web UI), OS/shell command history, Linux/Windows system logs, Windows Prefetch/Event Log/antivirus telemetry, or `pledge()` sandboxing on Windows/macOS (`pledge()` is Linux-only in `llamafile`).
- **What `SHA256SUMS` / `MODELS.SHA256` check**: Accidental file corruption (e.g. dirty exFAT unmounts). Because the manifests live inside the repository without an external detached signature, they do **not** protect against repository tampering.

## Adding Models & Updating Checksums

1. Place any `.llamafile` binary into `models/` with a `.llamafile.exe` suffix (enables Windows + POSIX execution without duplicating the binary).
2. Regenerate core script checksums after modifying launchers or helper scripts:
```sh
sha256sum ai.sh ai.ps1 ai.bat scripts/api_client.sh scripts/verify.sh > checksums/SHA256SUMS
```
3. Verify model binary integrity separately:
```sh
sha256sum -c checksums/MODELS.SHA256
```
