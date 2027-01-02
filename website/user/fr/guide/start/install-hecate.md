---
description: Installer l’exécutable hecate à partir d’une livraison - les archives et la vérification de leur somme de contrôle, les paquets Linux (deb, rpm, Arch, Alpine), le zip Windows, l’archive macOS, le plancher de la glibc et les versions préliminaires.
order: 2
source_hash: df748730ae658f2c
---

# Installer hecate

*Comment obtenir la commande `hecate` sur ma machine ?*

Ce guide installe l’exécutable `hecate` à partir d’une livraison (*release*) GitHub. L’exécutable est autonome : il
embarque Lua 5.5, LuaRocks et les modules natifs, de sorte que rien d’autre n’est à installer pour l’exécuter. C’est la
seule chose que vous installez : il crée vos projets, les lance et les teste.

```mermaid
flowchart TD
    D["Télécharger l’asset<br/>de votre plateforme"] --> V["Vérifier sa somme<br/>de contrôle"]
    V --> P["Mettre hecate<br/>dans votre PATH"]
    P --> C["hecate version<br/>affiche ce que c’est"]
    C --> N["Créer un projet"]
```

Le schéma est toute la procédure ; les sections ci-dessous donnent les commandes exactes de chaque plateforme. Dès que
`hecate version` répond, [créez votre premier projet](your-first-project.md).

La [page de téléchargement](../../../../download/fr/) liste les versions publiées, propose le fichier adapté à votre système et montre les sommes de contrôle. Chaque livraison a les mêmes assets, sur `https://github.com/hecate-framework/hecate/releases`. Une livraison se nomme
`<version>-<révision>` sans `v` : `0.1.0-1`. `<version>` est ce qu’affiche `hecate version` ; la révision compte les
livraisons de la même version. Les assets de la livraison `0.1.0-1` (les paquets Linux sont pour x86_64, et pour aarch64 (arm64) sauf le paquet Arch) :

| Plateforme | Asset |
|---|---|
| Linux, toute distribution | `hecate-0.1.0-1-linux-x86_64.tar.gz` |
| Debian, Ubuntu | `hecate_0.1.0-1_amd64.deb` |
| Fedora, RHEL et ses dérivées | `hecate-0.1.0-1.x86_64.rpm` |
| Arch Linux | `hecate-0.1.0-1-x86_64.pkg.tar.zst` |
| Alpine Linux | `hecate-0.1.0-r1.x86_64.apk` |
| macOS (Apple silicon) | `hecate-0.1.0-1-darwin-aarch64.tar.gz` |
| Windows (x86_64) | `hecate-0.1.0-1-windows-x86_64.zip` |
| Windows (arm64) | `hecate-0.1.0-1-windows-aarch64.zip` |

Chaque asset a un fichier de même nom auquel s’ajoute `.sha256`. Pour aarch64, `amd64` devient `arm64` et `x86_64` devient
`aarch64` dans le nom d’un paquet. La livraison contient aussi `SHA256SUMS` (la somme de contrôle de chaque fichier), les clés
publiques des signatures (`hecate-release.asc`, `hecate-apk.rsa.pub`) et la nomenclature de la livraison.

## Vérifier un téléchargement

Le fichier `.sha256` contient l’empreinte et le nom du fichier, au format de `sha256sum`. Mettez les deux fichiers dans
le même répertoire et vérifiez :

```sh
sha256sum -c hecate-0.1.0-1-linux-x86_64.tar.gz.sha256    # Linux
shasum -a 256 -c hecate-0.1.0-1-darwin-aarch64.tar.gz.sha256    # macOS
```

Sous Windows, comparez l’empreinte à la main :

```powershell
(Get-FileHash hecate-0.1.0-1-windows-x86_64.zip -Algorithm SHA256).Hash
Get-Content hecate-0.1.0-1-windows-x86_64.zip.sha256
```

Les builds de livraison portent aussi une attestation de provenance de construction, qui prouve que le fichier a été
construit par le workflow de livraison du dépôt à partir du commit étiqueté :

```sh
gh attestation verify hecate-0.1.0-1-linux-x86_64.tar.gz --repo hecate-framework/hecate
```

## Archive Linux

L’archive contient `hecate` à sa racine. Décompressez-la là où votre `PATH` cherche :

```sh
sudo tar -xzf hecate-0.1.0-1-linux-x86_64.tar.gz -C /usr/local/bin hecate
hecate version
```

## Paquets Linux

Les paquets s’installent à partir d’un fichier avec l’outil du système. Il n’y a pas de dépôt à ajouter. Le rpm, le paquet Arch et le
paquet Alpine sont signés (leur section dit quelle clé accepter), le deb ne l’est pas. Chaque paquet met les mêmes fichiers sur le système :

- `/usr/bin/hecate`
- les complétions pour bash (`/usr/share/bash-completion/completions/hecate`), zsh (`/usr/share/zsh/site-functions/_hecate`)
  et fish (`/usr/share/fish/vendor_completions.d/hecate.fish`)
- la licence, dans `/usr/share/doc/hecate/copyright` (deb) ou `/usr/share/licenses/hecate/LICENSE` (les autres)

Vérifiez d’abord le fichier, puis installez-le en root.

### Debian et Ubuntu

```sh
sudo apt install ./hecate_0.1.0-1_amd64.deb
```

`dpkg -i hecate_0.1.0-1_amd64.deb` fait la même chose sans résoudre les dépendances ; la seule est `libc6 (>= 2.28)`.
Retirez le paquet avec `sudo apt remove hecate`.

### Fedora, RHEL, AlmaLinux et Rocky Linux

```sh
sudo dnf install ./hecate-0.1.0-1.x86_64.rpm
```

Retirez-le avec `sudo dnf remove hecate`. Le paquet est signé avec la clé de la version (`hecate-release.asc`, un fichier de
la livraison). `dnf` ne vérifie pas lui-même la signature d’un fichier local : importez la clé et vérifiez-la vous-même.

```sh
sudo rpm --import hecate-release.asc
rpm --checksig ./hecate-0.1.0-1.x86_64.rpm
```

La réponse doit dire `digests signatures OK`.

### Arch Linux

Le paquet est accompagné d’une signature détachée, `hecate-0.1.0-1-x86_64.pkg.tar.zst.sig`, faite avec la clé de la
version (`hecate-release.asc`). Téléchargez les deux fichiers dans le même répertoire et faites confiance à la clé une
fois : `pacman` vérifie ensuite la signature lui-même.

```sh
sudo pacman-key --add hecate-release.asc
sudo pacman-key --lsign-key 25146B29262581F0817159776231CD18CE94C4AA
sudo pacman -U ./hecate-0.1.0-1-x86_64.pkg.tar.zst
```

Retirez-le avec `sudo pacman -R hecate`. Arch n’a aucun moyen d’écrire « avant la livraison » dans une version : une
version préliminaire `0.4.2rc1` se classe donc après `0.4.2` pour `pacman`. Retirez une version préliminaire avant
d’installer la version finale.

### Alpine Linux

```sh
sudo cp hecate-apk.rsa.pub /etc/apk/keys/
apk add ./hecate-0.1.0-r1.x86_64.apk
```

Le paquet est signé avec la clé de la version `hecate-apk.rsa.pub`, un fichier de la livraison : une fois placée dans
`/etc/apk/keys/`, `apk` vérifie la signature et n’a pas besoin de `--allow-untrusted`. Retirez le paquet avec `apk del hecate`.

Le paquet Alpine contient un exécutable lié statiquement à musl : il n’a donc besoin de rien d’autre du système. Un
exécutable statique ne peut pas charger de bibliothèques partagées : les modules Lua de votre projet et les modules
natifs intégrés à `hecate` fonctionnent, mais une dépendance avec du code C que `hecate install` compile ne peut pas
être chargée par lui sous Alpine.

### Mettre à jour

Un paquet est une mise à jour quand sa version est plus élevée : installez le fichier plus récent de la même façon. Les
versions des livraisons et des paquets sont écrites dans [Versions préliminaires](#pre-release-versions).

## macOS

Décompressez l’archive et mettez `hecate` dans votre `PATH` :

```sh
sudo tar -xzf hecate-0.1.0-1-darwin-aarch64.tar.gz -C /usr/local/bin hecate
hecate version
```

L’exécutable n’est ni signé ni notarisé. Un navigateur marque un fichier téléchargé comme mis en quarantaine, et
Gatekeeper refuse alors de l’exécuter ; `curl -LO` ne le marque pas. Si vous l’avez téléchargé avec un navigateur,
retirez la marque avec `xattr -d com.apple.quarantine /usr/local/bin/hecate`, une fois la somme de contrôle vérifiée.

## Windows

Décompressez le zip. Il contient trois fichiers qui doivent rester dans le même répertoire : `hecate.exe`, `lua55.dll` et
`lua55.lib` (la bibliothèque contre laquelle se lient les rocks construits sur votre machine). Mettez ce répertoire dans votre `PATH` (par exemple `C:\Program Files\hecate`) :

```powershell
Expand-Archive hecate-0.1.0-1-windows-x86_64.zip -DestinationPath "C:\Program Files\hecate"
[Environment]::SetEnvironmentVariable("Path", $env:Path + ";C:\Program Files\hecate", "User")
hecate version
```

Ouvrez un nouveau terminal après avoir changé `Path`.

## Ce dont `hecate install` a besoin

L’exécutable fonctionne sans rien d’autre. `hecate install` est différent : quelques rocks, dont `luv` (sur lequel repose
`hecate-reactor`), sont des rocks source qui contiennent du C, et LuaRocks les construit sur votre machine. Installez
d’abord un compilateur C et CMake :

- **Debian, Ubuntu :** `sudo apt install build-essential cmake`.
- **macOS :** `xcode-select --install`, puis `brew install cmake`.
- **Windows :** Visual Studio Build Tools avec la charge de travail « Développement Desktop en C++ », et CMake. Lancez
  `hecate install` dans une invite de commandes développeur (ou tout terminal où l’environnement MSVC est chargé) :
  MinGW n’est pas utilisé.

Une machine qui n’en a pas reçoit un message qui le dit, avec le nom de ce qui manque.

## libsodium, pour `hecate.security` {#libsodium-for-hecatesecurity}

Un projet qui dépend de `hecate-security` a aussi besoin de la bibliothèque libsodium, et d’un compilateur C pour
construire le rock `luasodium`. Les autres projets n’ont besoin ni de l’une ni de l’autre.

- **Debian, Ubuntu :** `sudo apt install libsodium-dev`.
- **Fedora, RHEL :** `sudo dnf install libsodium-devel`.
- **macOS :** `brew install libsodium`.
- **Windows :** `vcpkg install libsodium:x64-windows`.

Sous macOS et Windows, il faut indiquer à LuaRocks où se trouve la bibliothèque, avec `SODIUM_DIR=<prefix>`.
`hecate install` n’a pas d’option qui la transmette, et il n’a pas été vérifié qu’il y trouve la bibliothèque de
lui-même. Sous Windows, la DLL de libsodium doit aussi être dans le `PATH` quand l’application s’exécute, et LuaRocks
cherche `sodium.lib`, alors que vcpkg nomme le fichier `libsodium.lib`.

Le paquet Alpine ne peut pas charger `luasodium`, parce que son exécutable est statique.

## Linux et glibc

L’exécutable Linux est lié dynamiquement à la glibc, et exige la glibc 2.28 ou plus récente : il tourne sur RHEL 8 et
suivants, Debian 10 et suivants, Ubuntu 20.04 et suivants, et les distributions de cet âge. Pour tenir ce plancher, la
livraison le construit dans un conteneur AlmaLinux 8 (glibc 2.28), et l’étape d’empaquetage refuse un exécutable qui
exige une glibc plus récente. Le workflow de livraison installe les paquets dans Debian 12, Ubuntu 22.04, AlmaLinux 9,
Fedora, Arch Linux et Alpine 3.20 et exécute `hecate version` dans chacun avant que la livraison ne soit créée.

## Versions préliminaires {#pre-release-versions}

Une version préliminaire est la version suivie de `alpha`, `beta`, `rc` ou `pre` et d’un nombre : `0.4.2rc1` ; sa
livraison est `0.4.2rc1-1`, et GitHub la marque comme préliminaire (*pre-release*). Les archives gardent cette
graphie. Chaque format de paquet écrit la version préliminaire comme son propre outil le veut, de sorte qu’elle se classe
avant la version finale là où le format sait le dire :

| Livraison | deb | rpm | Arch | Alpine |
|---|---|---|---|---|
| `0.4.2-1` | `0.4.2-1` | `0.4.2`, release `1` | `0.4.2-1` | `0.4.2-r1` |
| `0.4.2rc1-1` | `0.4.2~rc1-1` | `0.4.2~rc1`, release `1` | `0.4.2rc1-1` | `0.4.2_rc1-r1` |

La version à l’intérieur du paquet est celle du tableau ; les noms de fichiers ne portent pas le tilde (GitHub le
réécrit dans le nom d’un asset) : les fichiers pour `0.4.2rc1-1` sont `hecate_0.4.2rc1-1_amd64.deb`,
`hecate-0.4.2rc1-1.x86_64.rpm`, `hecate-0.4.2rc1-1-x86_64.pkg.tar.zst` et `hecate-0.4.2_rc1-r1.x86_64.apk`.

## Ce qui viendra plus tard

C’est la première façon d’installer hecate, et elle est délibérément simple. Pas encore disponible :

- un paquet Arch pour arm64 (les autres paquets Linux et l’archive existent pour cette architecture) ;
- des dépôts apt, dnf, pacman et apk, qui donneraient des mises à jour par le système ;
- Homebrew, Scoop, winget, l’AUR et un installateur macOS ;
- la signature par clé du paquet `.deb` et des archives : ils sont vérifiés par leur `.sha256` et leur attestation
  (les paquets rpm, Arch et Alpine sont signés).

Pour installer `hecate` dans un workflow de CI de votre projet, utilisez plutôt l’action d’installation ; voyez
[Livrer sur un serveur](../ship-it/deliver-to-a-server.md).

## Aller plus loin

- [Créer votre premier projet](your-first-project.md) : l’étape suivante, de `hecate new` à une API qui tourne et que
  vous avez modifiée.
- [Commandes de tous les jours](create-and-run-a-project.md) : ce que fait chaque commande `hecate`, une fois
  l’exécutable installé.
- [Livrer sur un serveur](../ship-it/deliver-to-a-server.md) : l’action d’installation pour votre CI, et l’archive de
  livraison d’un projet.
