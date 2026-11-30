# AI_Portable

Portable, zero-trace, cross-platform local AI inference environment built on `llamafile` (Cosmopolitan APE) for USB drives (Ventoy / exFAT).

> Complete Spanish operations runbook: [MANUAL_DE_USO.md](MANUAL_DE_USO.md)

## Directory Layout

```text
AI_Portable/
├── .ventoyignore                              # Prevents Ventoy boot menu from scanning this directory
├── ai.sh                                      # Unified POSIX launcher (Linux / macOS / BSD / Live Rescue)
├── ai.bat                                     # Windows CMD double-click launcher
├── ai.ps1                                     # Windows PowerShell hardware-adaptive launcher
├── config/
│   ├── defaults.env                           # Runtime defaults (host, port, mode, zero-trace)
│   └── system_prompts/systems_engineer.txt    # Concise systems engineering system prompt
├── models/
│   └── Llama-3.2-3B-Instruct-Q4_K_M.llamafile.exe  # Single APE binary (runs on Windows & POSIX)
├── checksums/
│   └── SHA256SUMS                             # Cryptographic integrity manifest
└── scripts/
    ├── verify.sh                              # Integrity, inference, HTTP API & zero-trace test suite
    └── api_client.sh                          # Dependency-free POSIX curl client
```

## Quick Start

### Linux / macOS / SystemRescue (bypasses `noexec` mounts & Wine `binfmt_misc`)
```sh
# Start Web UI + OpenAI API on http://127.0.0.1:8080
sh ai.sh

# Stage model into RAM (/dev/shm) for <1s reloads and safe USB removal
sh ai.sh server --ram

# Interactive terminal chat (headless)
sh ai.sh chat

# Non-interactive CLI pipeline
sh ai.sh cli -p "Explain POSIX select vs epoll" -n 128 --temp 0

# Run full verification suite
sh ai.sh verify
```

### Windows 10 / 11 / WinPE
- Double-click `ai.bat` (runs natively in CMD without requiring PowerShell script execution permissions, ideal for `AllSigned` / WinPE environments) or run from CMD:
```bat
ai.bat server
ai.bat chat
ai.bat cli -p "Explain chkdsk /f" -n 128 --temp 0
```
- Or from PowerShell (if local script execution is permitted/signed):
```powershell
.\ai.ps1 -Mode server
```

## OpenAI-Compatible Local API

When running in `server` mode:
- **Endpoint**: `http://127.0.0.1:8080/v1/chat/completions`
- **CLI Client**:
```sh
sh scripts/api_client.sh "Write a POSIX sh trap cleanup example"
```

## Adding Models & Updating Checksums

1. Place any `.llamafile` binary into `models/` with a `.llamafile.exe` suffix (enables native Windows + POSIX execution with zero duplication).
2. Regenerate the integrity manifest:
```sh
cd /media/ruben/Ventoy/AI_Portable
sha256sum models/*.llamafile* ai.sh ai.ps1 ai.bat config/defaults.env config/system_prompts/* scripts/*.sh README.md MANUAL_DE_USO.md > checksums/SHA256SUMS
```
