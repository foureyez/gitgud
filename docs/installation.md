# Installation

## Requirements

- **git** on your `PATH`. gitgud runs the `git` executable for everything, so it behaves exactly like
  your own git (hooks, signing, credential helpers, config). A recent git is recommended (2.20+); the
  oldest it can work with is 2.11, which introduced `status --porcelain=v2`.
- A terminal with **UTF-8** and at least **80×24** cells. True colour is optional: without it the themes
  fall back to 256 or 16 colours (see [Colour depth](configuration.md#colour-depth)). Mouse support is optional too.
- Linux, macOS or Windows 10+ (Windows Terminal recommended). macOS and Linux are what gitgud is developed
  and tested on; the Windows build compiles and is released, but its runtime behaviour has not been
  tested on real machines yet, so reports are welcome.

## Download a release

Every release has one archive per platform plus a `SHA256SUMS` file:

| Platform | Archive |
|---|---|
| Linux (x86-64) | `gitgud-<version>-linux-amd64.tar.gz` |
| macOS (Apple silicon) | `gitgud-<version>-macos-arm64.tar.gz` |
| Windows (x86-64) | `gitgud-<version>-windows-amd64.zip` |

Download the one for your system from the project's **Releases** page, then:

```bash
# Linux / macOS
tar -xzf gitgud-v0.0.1-preview-macos-arm64.tar.gz
sudo install -m 755 gitgud-v0.0.1-preview-macos-arm64/gitgud /usr/local/bin/gitgud
# no root access? use ~/.local/bin (make sure it is on your PATH)
mkdir -p ~/.local/bin && install -m 755 gitgud-v0.0.1-preview-macos-arm64/gitgud ~/.local/bin/gitgud
```

```powershell
# Windows (PowerShell): unzip, then put gitgud.exe in a folder on your PATH
Expand-Archive gitgud-v0.0.1-preview-windows-amd64.zip -DestinationPath .
New-Item -ItemType Directory -Force $env:USERPROFILE\bin | Out-Null
Move-Item gitgud-v0.0.1-preview-windows-amd64\gitgud.exe $env:USERPROFILE\bin\
```

To verify the download, compare the checksum of the archive (`shasum -a 256 <archive>` on macOS,
`sha256sum <archive>` on Linux, `Get-FileHash <archive>` in PowerShell) with its line in `SHA256SUMS`.

> **macOS:** the binary is not code-signed. If Gatekeeper blocks a browser-downloaded copy, clear the
> quarantine flag once: `xattr -d com.apple.quarantine /usr/local/bin/gitgud`.

## Build from source

You need [Odin](https://odin-lang.org/) (the version CI uses is pinned in
[`.github/actions/setup-odin`](https://github.com/foureyez/gitgud/blob/main/.github/actions/setup-odin/action.yml); a current `dev-` nightly works).

```bash
git clone <repository-url> gitgud && cd gitgud
bash build.sh release            # Linux / macOS  ->  ./build/gitgud
build.bat release                # Windows        ->  build\gitgud.exe

sudo install -m 755 build/gitgud /usr/local/bin/gitgud     # optional: put it on your PATH
```

`ODIN=/path/to/odin bash build.sh release` selects an Odin that is not on your `PATH`, and
`GITGUD_VERSION=v1.2.3 bash build.sh release` sets the version shown in the status bar
(local builds show `v0.0.1-preview`).

## Check the installation

```bash
gitgud --version       # prints the version
gitgud --themes        # lists the colour themes with colour swatches
gitgud --help
```

The first time it runs, gitgud creates its [config directory](configuration.md#where-the-config-file-lives)
with a `config` file and a `gitgud.log`. To uninstall, delete the binary and that directory.
