<img src="docs/icon.png" width="88" align="right" alt="">

# Approver

A macOS app that answers AI agents' permission prompts in the background. Pick the apps and threads, then choose **Approve all**, **Deny all**, or **Off**.

For example, if Codex is waiting for permission to run tests behind your editor, Approver can click the button while you keep typing. It also handles terminal menus and confirmation questions in chat.

## Build and test

On **macOS 14+** with Apple's Command Line Tools and either Python 3.12 or [Homebrew](https://brew.sh/), run

```sh
git clone https://github.com/alymoursy/approver.git ~/approver
cd ~/approver
make dev
```

This creates `.venv`, installs the pinned Python packages, runs the tests, and builds and verifies `build/Approver.app`. If Python 3.12 is missing, it uses Homebrew to install it. No API key, desktop permissions, or Xcode project needed.

Run `open build/Approver.app` to look around. It starts **Off**. The thread picker and active modes use real services, even in a local build.

## Set up for daily use

> **Before enabling a mode**
>
> Approver can approve a destructive command or send a chat reply on your behalf. It sends screenshots and window text to Claude, which can incur API charges. A thread filter limits actions, but other threads can still appear in a screenshot. Use it only in apps where you are comfortable with both the data sharing and the actions.

From the checkout, run

```sh
bash setup.sh
```

1. Setup builds and installs `/Applications/Approver.app` and installs [Cua Driver](https://cua.ai/docs/cua-driver/quickstart) if needed. Keep the checkout in place. The app runs its Python engine from there.
2. Paste your [Claude API key](https://platform.claude.com/settings/keys) at the hidden prompt or press Return to sign in through the Anthropic `ant` CLI. Setup checks [model access](https://platform.claude.com/docs/en/api/models/retrieve). Browser sign-in requires Homebrew if the CLI is missing. Live use requires API credit.
3. Grant **Accessibility** and **Screen Recording** to Cua Driver when prompted. Reopen the driver if macOS asks.
4. In **Selected apps**, review the preselected AI apps, editors and terminals. Start with one test app. Use **All threads** next to it to limit actions to particular thread titles. Switch on a mode when ready.

Watch **Activity** to see what happened. Choose **Off** or close the window to stop the engine. You can rerun setup after fixing a missing dependency or moving the checkout.

## What the engine does

Every two seconds, [Cua Driver](https://github.com/trycua/cua) takes snapshots of selected windows, including covered windows. When a changed window settles, Approver sends it to [Claude](https://platform.claude.com/docs/en/models/overview). Claude can inspect controls, click buttons, switch background threads, and send keystrokes or short replies. Approver blocks typing and key presses in the foreground window. It can still click there.

- **Approve all** can send “Yes, go ahead.” If an agent hands a step back to you, Approver can ask it to do the step instead. A cooldown limits repeated requests.
- **Deny all** can decline a prompt or send “No, don't do that.”
- **All apps** includes browsers and other windows outside the default set. It excludes [a list of known messaging apps](approver.py), which cannot cover every chat or site.

Thread filters match parts of window titles. Similar names can match, and some apps omit thread names. The model can misread prompts, drafts or content on screen. Keep sensitive windows and workflows out of scope.

## Developer commands

| Command | What it does |
| --- | --- |
| `make dev` | Run tests, compile Swift from source and verify the local app |
| `make test` | Run the isolated tests without building Swift |
| `make doctor` | Check local tools, package imports and Mac permissions without contacting Claude |
| `make install` | Run guided setup for live use |
| `./run.sh --help` | Show the engine commands |

See [Contributing](CONTRIBUTING.md) for the code map, CLI configuration, troubleshooting and packaging.

## Local data

Settings live under `~/Library/Application Support/Approver/`. A pasted key is saved as plain text in `api_key` with owner-only permissions. `scope.json` contains app and thread choices. Optional `personal.json` values enter the model prompt and may appear in chat.

The activity log at `~/Library/Logs/Approver.log` can include window titles, conversation text and actions. Keep logs, screenshots, settings and keys out of issues and pull requests.

[MIT license](LICENSE)
