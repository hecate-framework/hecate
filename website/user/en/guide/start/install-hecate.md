---
description: Install the hecate executable from a release - the archives and how to verify their checksum, the Linux packages (deb, rpm, Arch, Alpine), the Windows zip, the macOS archive, the glibc floor and pre-release versions.
order: 2
---

# Install hecate

*How do I get the `hecate` command on my machine?*

This guide installs the `hecate` executable from a GitHub release. The
executable is self-contained: it carries Lua 5.5, LuaRocks and the native modules, so nothing else has to be installed to
run it. It is the only thing you install: it creates your projects, runs them and tests them.

```mermaid
flowchart TD
    D["Download the asset<br/>of your platform"] --> V["Verify its checksum"]
    V --> P["Put hecate<br/>on your PATH"]
    P --> C["hecate version<br/>prints what it is"]
    C --> N["Create a project"]
```

The picture is the whole procedure; the sections below give the exact commands for each platform. Once `hecate version`
answers, [create your first project](your-first-project.md).

The [download page](../../../../download/en/) lists the published versions, suggests the file for your system and shows the checksums. Every release has the same assets, on `https://github.com/hecate-framework/hecate/releases`. A release is named
`<version>-<revision>` with no `v`: `0.1.0-1`. `<version>` is what `hecate version` prints; the revision counts the
releases of the same version. The assets of release `0.1.0-1` (the Linux packages are for x86_64, and for aarch64 (arm64) except the Arch package):

| Platform | Asset |
|---|---|
| Linux, any distribution | `hecate-0.1.0-1-linux-x86_64.tar.gz` |
| Debian, Ubuntu | `hecate_0.1.0-1_amd64.deb` |
| Fedora, RHEL and its derivatives | `hecate-0.1.0-1.x86_64.rpm` |
| Arch Linux | `hecate-0.1.0-1-x86_64.pkg.tar.zst` |
| Alpine Linux | `hecate-0.1.0-r1.x86_64.apk` |
| macOS (Apple silicon) | `hecate-0.1.0-1-darwin-aarch64.tar.gz` |
| Windows (x86_64) | `hecate-0.1.0-1-windows-x86_64.zip` |
| Windows (arm64) | `hecate-0.1.0-1-windows-aarch64.zip` |

Each asset has a file of the same name with `.sha256` added. For aarch64, `amd64` becomes `arm64` and `x86_64` becomes
`aarch64` in the name of a package. The release also holds `SHA256SUMS` (the checksum of every file), the public keys of the
signatures (`hecate-release.asc`, `hecate-apk.rsa.pub`) and the bill of materials of the release.

## Verify a download

The `.sha256` file holds the digest and the file name, in the format of `sha256sum`. Put both files in the same directory
and check:

```sh
sha256sum -c hecate-0.1.0-1-linux-x86_64.tar.gz.sha256    # Linux
shasum -a 256 -c hecate-0.1.0-1-darwin-aarch64.tar.gz.sha256    # macOS
```

On Windows, compare the digest by hand:

```powershell
(Get-FileHash hecate-0.1.0-1-windows-x86_64.zip -Algorithm SHA256).Hash
Get-Content hecate-0.1.0-1-windows-x86_64.zip.sha256
```

Release builds also carry a build provenance attestation, which proves that the file was built by the release workflow
of the repository from the tagged commit:

```sh
gh attestation verify hecate-0.1.0-1-linux-x86_64.tar.gz --repo hecate-framework/hecate
```

## Linux archive

The archive holds `hecate` at its root. Unpack it where your `PATH` looks:

```sh
sudo tar -xzf hecate-0.1.0-1-linux-x86_64.tar.gz -C /usr/local/bin hecate
hecate version
```

## Linux packages

The packages install from a file with the tool of the system. There is no repository to add. The rpm, the Arch package and the Alpine package are signed (their section tells which key
to trust), the deb is not. Every
package puts the same files on the system:

- `/usr/bin/hecate`
- the completions for bash (`/usr/share/bash-completion/completions/hecate`), zsh (`/usr/share/zsh/site-functions/_hecate`)
  and fish (`/usr/share/fish/vendor_completions.d/hecate.fish`)
- the licence, in `/usr/share/doc/hecate/copyright` (deb) or `/usr/share/licenses/hecate/LICENSE` (the others)

Verify the file first, then install it as root.

### Debian and Ubuntu

```sh
sudo apt install ./hecate_0.1.0-1_amd64.deb
```

`dpkg -i hecate_0.1.0-1_amd64.deb` does the same without resolving dependencies; the only one is `libc6 (>= 2.28)`. Remove
the package with `sudo apt remove hecate`.

### Fedora, RHEL, AlmaLinux and Rocky Linux

```sh
sudo dnf install ./hecate-0.1.0-1.x86_64.rpm
```

Remove it with `sudo dnf remove hecate`. The package is signed with the release key (`hecate-release.asc`, an asset of the
release). `dnf` does not check the signature of a local file by itself: import the key and check it yourself.

```sh
sudo rpm --import hecate-release.asc
rpm --checksig ./hecate-0.1.0-1.x86_64.rpm
```

The answer must say `digests signatures OK`.

### Arch Linux

The package comes with a detached signature, `hecate-0.1.0-1-x86_64.pkg.tar.zst.sig`, made with the release key
(`hecate-release.asc`). Download both files into the same directory and trust the key once; `pacman` then checks the
signature by itself.

```sh
sudo pacman-key --add hecate-release.asc
sudo pacman-key --lsign-key 25146B29262581F0817159776231CD18CE94C4AA
sudo pacman -U ./hecate-0.1.0-1-x86_64.pkg.tar.zst
```

Remove it with `sudo pacman -R hecate`. Arch has no way to write "before the release" in a version, so a pre-release
`0.4.2rc1` sorts after `0.4.2` for `pacman`: remove a pre-release before you install the final version.

### Alpine Linux

```sh
sudo cp hecate-apk.rsa.pub /etc/apk/keys/
apk add ./hecate-0.1.0-r1.x86_64.apk
```

The package is signed with the release key `hecate-apk.rsa.pub`, an asset of the release: once it is in `/etc/apk/keys/`,
`apk` checks the signature and needs no `--allow-untrusted`. Remove the package with `apk del hecate`.

The Alpine package holds an executable that is linked statically against musl, so it needs nothing else from the system.
A static executable cannot load shared libraries: the Lua modules of your project and the native modules built into
`hecate` work, but a dependency with C code that `hecate install` compiles cannot be loaded by it on Alpine.

### Updating

A package is an update when it has a higher version: install the newer file the same way. The versions of the releases and
of the packages are written in [Pre-release versions](#pre-release-versions).

## macOS

Unpack the archive and put `hecate` on your `PATH`:

```sh
sudo tar -xzf hecate-0.1.0-1-darwin-aarch64.tar.gz -C /usr/local/bin hecate
hecate version
```

The executable is not signed or notarized. A browser marks a downloaded file as quarantined, and Gatekeeper then refuses
to run it; `curl -LO` does not mark it. If you downloaded it with a browser, remove the mark with
`xattr -d com.apple.quarantine /usr/local/bin/hecate`, once you have verified the checksum.

## Windows

Unpack the zip. It holds three files that must stay in the same directory: `hecate.exe`, `lua55.dll` and `lua55.lib` (the
library that the rocks built on your machine link against). Put that directory on your `PATH` (for example `C:\Program Files\hecate`):

```powershell
Expand-Archive hecate-0.1.0-1-windows-x86_64.zip -DestinationPath "C:\Program Files\hecate"
[Environment]::SetEnvironmentVariable("Path", $env:Path + ";C:\Program Files\hecate", "User")
hecate version
```

Open a new terminal after you change `Path`.

## What `hecate install` needs

The executable runs without anything else installed. `hecate install` is different: a few rocks, `luv` among them (it is
what `hecate-reactor` stands on), are source rocks that contain C, and LuaRocks builds them on your machine. Install a
C compiler and CMake first:

- **Debian, Ubuntu:** `sudo apt install build-essential cmake`.
- **macOS:** `xcode-select --install`, then `brew install cmake`.
- **Windows:** Visual Studio Build Tools with the "Desktop development with C++" workload, and CMake. Run `hecate
  install` in a Developer Command Prompt (or any terminal where the MSVC environment is loaded): MinGW is not used.

A machine without them gets a message that says so, with the name of what is missing.

## libsodium, for `hecate.security`

A project that depends on `hecate-security` also needs the libsodium library, and a C compiler to build the rock
`luasodium`. Other projects need neither.

- **Debian, Ubuntu:** `sudo apt install libsodium-dev`.
- **Fedora, RHEL:** `sudo dnf install libsodium-devel`.
- **macOS:** `brew install libsodium`.
- **Windows:** `vcpkg install libsodium:x64-windows`.

On macOS and Windows, LuaRocks must be told where the library is, with `SODIUM_DIR=<prefix>`. `hecate install` has no
option that passes it, and it has not been checked that it finds the library by itself there. On Windows, the DLL of
libsodium must also be on `PATH` when the application runs, and LuaRocks looks for `sodium.lib`, while vcpkg names the
file `libsodium.lib`.

The Alpine package cannot load `luasodium`, because its executable is static.

## Linux and glibc

The Linux executable links dynamically against glibc, and needs glibc 2.28 or later: it runs on RHEL 8 and later, Debian
10 and later, Ubuntu 20.04 and later, and the distributions of that age. To keep that floor, the release builds it in an
AlmaLinux 8 container (glibc 2.28), and the packaging step refuses an executable that needs a newer glibc. The release
workflow installs the packages in Debian 12, Ubuntu 22.04, AlmaLinux 9, Fedora, Arch Linux and Alpine 3.20 and runs
`hecate version` in each of them before the release is created.

## Pre-release versions

A pre-release is the version followed by `alpha`, `beta`, `rc` or `pre` and a number: `0.4.2rc1`; its release is
`0.4.2rc1-1`, and GitHub marks it as a pre-release. The archives keep that spelling. Each package format spells the
pre-release as its own tool wants, so that it sorts before the final version where the format can say it:

| Release | deb | rpm | Arch | Alpine |
|---|---|---|---|---|
| `0.4.2-1` | `0.4.2-1` | `0.4.2`, release `1` | `0.4.2-1` | `0.4.2-r1` |
| `0.4.2rc1-1` | `0.4.2~rc1-1` | `0.4.2~rc1`, release `1` | `0.4.2rc1-1` | `0.4.2_rc1-r1` |

The version inside the package is the one of the table; the file names do not carry the tilde (GitHub rewrites it in the
name of an asset): the files for `0.4.2rc1-1` are `hecate_0.4.2rc1-1_amd64.deb`, `hecate-0.4.2rc1-1.x86_64.rpm`,
`hecate-0.4.2rc1-1-x86_64.pkg.tar.zst` and `hecate-0.4.2_rc1-r1.x86_64.apk`.

## What comes later

This is the first way to install hecate, and it is deliberately plain. Not available yet:

- an Arch package for arm64 (the other Linux packages and the archive exist for it);
- apt, dnf, pacman and apk repositories, which would give updates through the system;
- Homebrew, Scoop, winget, the AUR and a macOS installer;
- a key signature on the `.deb` package and on the archives: they are checked by their `.sha256` and their attestation
  (the rpm, Arch and Alpine packages are signed).

To install `hecate` in a CI workflow of your project, use the setup action instead; see
[Deliver to a server](../ship-it/deliver-to-a-server.md).

## Going further

- [Create your first project](your-first-project.md): the next step, from `hecate new` to a running API that you changed.
- [Everyday commands](create-and-run-a-project.md): what each `hecate` command does, once the executable is installed.
- [Deliver to a server](../ship-it/deliver-to-a-server.md): the setup action for your CI, and the release archive of a
  project.
