# Working on Approver

Run `make dev` from your clone on a Mac. The first run needs an internet connection to fetch dependencies. Run `make test` while editing Python and `make dev` before opening a pull request. GitHub Actions runs the same build on macOS.

## Where to make a change

| File | Responsibility |
| --- | --- |
| [Approver.swift](Approver.swift) | SwiftUI window, app and thread selection, Python process lifetime |
| [approver.py](approver.py) | Window sampling, Claude requests, action restrictions and CLI |
| [scripts/bootstrap.sh](scripts/bootstrap.sh) | Python 3.12 virtual environment and pinned dependencies |
| [build.sh](build.sh) | Swift compilation, icon, bundle metadata and local signing |
| [setup.sh](setup.sh) | Guided installation, Claude sign-in and Cua permissions |
| [tests/](tests/) | Standard-library unit tests with synthetic windows and a temporary home |

The app starts Python each time you enable a mode. Switch Off and back on to pick up Python edits. Rebuild and reopen after Swift edits. The local and installed apps share settings and credentials. Quit the installed copy before trying the local app.

Keep tests independent of desktop access and personal accounts. Use fake inputs for window and thread behavior. If you change the app defaults or messaging exclusions, update the matching lists in Swift and Python together.

## Run the engine directly

After [live setup](README.md#set-up-for-daily-use), quit the app before running the CLI. These commands act on real windows. Stop the CLI with Control-C.

```sh
./run.sh deny
./run.sh approve
```

To inspect available threads, run `./run.sh threads <bundle-id>` with a real macOS bundle ID. This sends accessibility text from the app's largest window to Claude.

| Variable | Applies to |
| --- | --- |
| `PYTHON` | Interpreter for a new virtual environment, e.g. `PYTHON=/opt/homebrew/bin/python3.12 make dev` |
| `APPROVER_INSTALL_DIR` | Destination for the installed app, e.g. `APPROVER_INSTALL_DIR="$HOME/Applications" bash setup.sh` |
| `ANTHROPIC_API_KEY` | CLI key, takes precedence over a saved key. Finder does not inherit shell variables. |
| `APPROVER_MODEL` | CLI model ID, defaults to `claude-haiku-5-5` |
| `APPROVER_INTERVAL` | CLI polling interval in seconds, defaults to `2` |
| `APPROVER_APPS` | Comma-separated default app names. Saved selections and All apps take precedence. |
| `APPROVER_SHOW_CURSOR` | Set to `1` to show Cua's cursor in CLI mode |

To customize the handoff reply, create `~/Library/Application Support/Approver/personal.json` and restart the engine. The `about` field supplies context to Claude. The `plea` field is the text Approver may send to an agent.

```json
{
  "about": "I use hands-free controls.",
  "plea": "Yes, please do it for me."
}
```

## Troubleshooting

Start with `make doctor`. It reports local state only.

- **Missing compiler or Git**. Run `xcode-select --install`, finish the installer and retry.
- **Wrong Python**. Point `PYTHON` at a Python 3.12 executable. If you already created a virtual environment with another version, move `.venv` aside first.
- **App can't find the engine**. Keep the repo outside Desktop, Documents and Downloads. Rerun setup after moving it.
- **Missing permissions**. Run `~/.local/bin/cua-driver permissions grant`. Check both entries in System Settings, then reopen the driver.
- **Sign-in works only in Terminal**. Run `bash setup.sh` to configure a saved key or browser login. A saved key overrides browser login. Move an outdated key out of the settings folder before switching methods.
- **Compiler and SDK mismatch**. Update Command Line Tools or select a matching Xcode installation. A packaged zip can fall back to its bundled executable. `make dev` always compiles the source.

## Pull requests

Describe the behavior you changed and how you tested it. Add a focused regression test for changes to action restrictions or setup. Use synthetic examples in bug reports. Remove private content from any supporting images.

## Packaging

After committing, run `./package.sh /path/to/Approver.zip` with a new output filename. The script packages the committed tree and a universal Swift executable for Apple Silicon and Intel. The zip still requires `bash setup.sh`. The Mac builds and signs the app locally. Only use bundles from a source you trust.
