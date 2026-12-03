#!/usr/bin/env bash
# Public download entry point. Product sources remain in the private repository.
set -Eeuo pipefail

panel_architecture() {
  case "$1" in
    x86_64|amd64) printf '%s\n' amd64 ;;
    aarch64|arm64) printf '%s\n' arm64 ;;
    *) printf 'Architecture non prise en charge : %s\n' "$1" >&2; return 2 ;;
  esac
}

panel_valid_version() {
  [[ "$1" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.-]+)?$ && ${#1} -le 100 ]]
}

panel_download_tools() {
  local missing=false program
  for program in curl jq tar gzip sha256sum flock; do
    command -v "$program" >/dev/null 2>&1 || missing=true
  done
  if [[ ! -s /etc/ssl/certs/ca-certificates.crt && ! -s /etc/pki/tls/certs/ca-bundle.crt && ! -s /var/lib/ca-certificates/ca-bundle.pem ]]; then
    missing=true
  fi
  [[ "$missing" == true ]] || return 0
  printf '%s\n' 'Préparation automatique des outils de téléchargement…'
  if command -v apt-get >/dev/null 2>&1; then
    DEBIAN_FRONTEND=noninteractive apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 install -y --no-install-recommends ca-certificates curl jq tar gzip coreutils util-linux
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y ca-certificates curl jq tar gzip coreutils util-linux
  elif command -v yum >/dev/null 2>&1; then
    yum install -y ca-certificates curl jq tar gzip coreutils util-linux
  elif command -v zypper >/dev/null 2>&1; then
    zypper --non-interactive install --no-recommends ca-certificates curl jq tar gzip coreutils util-linux
  elif command -v pacman >/dev/null 2>&1; then
    pacman -Syu --needed --noconfirm ca-certificates curl jq tar gzip coreutils util-linux
  else
    printf '%s\n' 'Gestionnaire de paquets Linux non pris en charge.' >&2
    return 2
  fi
}

panel_fetch() {
  curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
    --tlsv1.2 --connect-timeout 20 --retry 3 --max-filesize 1073741824 \
    --header 'Accept: application/vnd.github+json' --header 'User-Agent: panel-installer' \
    --output "$2" "$1"
}

panel_select_release() {
  # A complete release must contain the package AND its corresponding checksum.
  # Prefer stable releases; until one exists, use the latest published test release.
  jq -e --arg arch "$2" '
    [ .[] | select(.draft == false) |
      .tag_name as $tag |
      select(any(.assets[]?; .state == "uploaded" and .name == ("panel-" + $tag + "-linux-" + $arch + ".tar.gz"))) |
      select(any(.assets[]?; .state == "uploaded" and .name == ("panel-" + $tag + "-linux-" + $arch + ".tar.gz.sha256")))
    ] | (map(select(.prerelease == false))[0] // .[0]) // error("Aucun paquet publié pour cette architecture")
  ' "$1"
}

panel_verify_checksum() {
  local archive="$1" checksum="$2" name="$3" expected reported extra actual
  local -a lines
  mapfile -t lines < "$checksum"
  [[ ${#lines[@]} == 1 ]] || { echo 'Empreinte publiée invalide.' >&2; return 1; }
  read -r expected reported extra <<< "${lines[0]%$'\r'}"
  reported="${reported#\*}"
  [[ "$expected" =~ ^[a-fA-F0-9]{64}$ && "$reported" == "$name" && -z "$extra" ]] || {
    echo 'Le fichier SHA-256 ne correspond pas au paquet demandé.' >&2; return 1;
  }
  actual="$(sha256sum "$archive")"
  [[ "${actual%% *}" == "${expected,,}" ]] || { echo 'Paquet altéré ou téléchargement incomplet ; installation arrêtée.' >&2; return 1; }
}

panel_unpack() {
  local archive="$1" directory="$2" listing="$3" member line count=0
  tar -tzf "$archive" > "$listing"
  while IFS= read -r member; do
    ((count+=1))
    [[ $count -le 10000 && "$member" =~ ^[A-Za-z0-9._/-]+$ && "$member" != /* && "/$member/" != *'/../'* && "/$member/" != *'/./'* && "$member" != *'//'* ]] || {
      echo 'Chemin interdit dans le paquet.' >&2; return 1;
    }
  done < "$listing"
  [[ $count -gt 0 ]] || return 1
  tar -tvzf "$archive" > "$listing"
  while IFS= read -r line; do
    [[ "${line:0:1}" == - || "${line:0:1}" == d ]] || { echo 'Lien ou fichier spécial interdit dans le paquet.' >&2; return 1; }
  done < "$listing"
  mkdir -m 0700 "$directory"
  tar -xzf "$archive" --no-same-owner --no-same-permissions --keep-old-files -C "$directory"
}

panel_main() {
  local repository='natsenack/panel-web-hebergement-downloads'
  local version='' architecture api cache package name release_version installed_version
  local -a installer_arguments=()
  while (($#)); do
    case "$1" in
      --help|-h)
        printf '%s\n' 'Usage : sudo bash panel-installer.sh [--version VERSION] [-- options-installation]'
        printf '%s\n' 'Télécharge le bon paquet, le vérifie et prépare automatiquement le serveur jusqu’au wizard.'
        return 0 ;;
      --version)
        [[ $# -ge 2 ]] || { echo 'Version manquante.' >&2; return 2; }
        version="$2"; shift 2 ;;
      --) shift; installer_arguments=("$@"); break ;;
      *) installer_arguments+=("$1"); shift ;;
    esac
  done
  [[ -z "$version" ]] || panel_valid_version "$version" || { echo 'Version invalide.' >&2; return 2; }
  [[ "$OSTYPE" == linux* ]] || { echo 'Lancer ce script sur le serveur Linux cible.' >&2; return 2; }
  if [[ $EUID != 0 ]]; then
    echo 'Lancer le script en root ou avec sudo bash panel-installer.sh.' >&2
    return 2
  fi
  export PATH=/usr/sbin:/usr/bin:/sbin:/bin
  [[ -d /run/systemd/system ]] || { echo 'Le Linux cible doit démarrer avec systemd actif.' >&2; return 2; }
  architecture="$(panel_architecture "$(uname -m)")"
  installed_version=''
  if [[ -f /var/lib/panel-install/state.json && -L /opt/panel/current ]]; then
    installed_version="$(readlink /opt/panel/current)"
    installed_version="${installed_version##*/}"
    panel_valid_version "$installed_version" || { echo 'Version installée invalide.' >&2; return 2; }
    if [[ -n "$version" && "$version" != "$installed_version" ]]; then
      echo 'Une autre version est déjà installée. La mise à niveau automatique n’est pas encore disponible.' >&2
      return 2
    fi
    version="$installed_version"
  fi
  panel_download_tools
  umask 077
  cache=/var/cache/panel-installer
  [[ ! -L "$cache" ]] || { echo 'Cache d’installation non sûr.' >&2; return 2; }
  if [[ -e "$cache" && "$(stat -c '%u' "$cache")" != 0 ]]; then
    echo 'Le cache d’installation doit appartenir à root.' >&2; return 2
  fi
  install -d -m 0700 "$cache"
  [[ ! -L "$cache/lock" && ! -L "$cache/selected-version" && ! -L "$cache/packages" ]] || return 2
  exec 9>"$cache/lock"
  flock -n 9 || { echo 'Une autre installation est déjà en cours.' >&2; return 2; }
  # A retry stays on the same version; downloading a newer release is not an upgrade.
  if [[ -z "$version" && -f "$cache/selected-version" ]]; then
    version="$(< "$cache/selected-version")"
  fi
  [[ -z "$version" ]] || panel_valid_version "$version" || { echo 'Version mémorisée invalide.' >&2; return 2; }
  PANEL_DOWNLOAD_WORK="$(mktemp -d "$cache/.download-XXXXXXXX")"
  trap 'if [[ "${PANEL_DOWNLOAD_WORK:-}" == /var/cache/panel-installer/.download-* ]]; then rm -rf -- "$PANEL_DOWNLOAD_WORK"; fi' EXIT
  api="https://api.github.com/repos/$repository"
  if [[ -z "$version" ]]; then
    printf '%s\n' 'Recherche du dernier paquet disponible…'
    panel_fetch "$api/releases?per_page=100" "$PANEL_DOWNLOAD_WORK/releases.json" || {
      echo 'Aucun téléchargement public disponible. Le dépôt de distribution et sa release doivent être publiés.' >&2; return 1;
    }
    panel_select_release "$PANEL_DOWNLOAD_WORK/releases.json" "$architecture" > "$PANEL_DOWNLOAD_WORK/release.json"
    version="$(jq -er '.tag_name' "$PANEL_DOWNLOAD_WORK/release.json")"
    panel_valid_version "$version" || { echo 'Tag de release invalide.' >&2; return 1; }
  fi
  name="panel-$version-linux-$architecture.tar.gz"
  package="$cache/packages/$version-$architecture"
  [[ ! -L "$package" ]] || return 2
  if [[ ! -d "$package" ]]; then
    printf 'Téléchargement du panel %s (%s)…\n' "$version" "$architecture"
    panel_fetch "https://github.com/$repository/releases/download/$version/$name" "$PANEL_DOWNLOAD_WORK/$name"
    panel_fetch "https://github.com/$repository/releases/download/$version/$name.sha256" "$PANEL_DOWNLOAD_WORK/$name.sha256"
    panel_verify_checksum "$PANEL_DOWNLOAD_WORK/$name" "$PANEL_DOWNLOAD_WORK/$name.sha256" "$name"
    panel_unpack "$PANEL_DOWNLOAD_WORK/$name" "$PANEL_DOWNLOAD_WORK/package" "$PANEL_DOWNLOAD_WORK/archive-list.txt"
    [[ -x "$PANEL_DOWNLOAD_WORK/package/bin/panel-install" && -f "$PANEL_DOWNLOAD_WORK/package/install.sh" ]] || { echo 'Paquet incomplet.' >&2; return 1; }
    "$PANEL_DOWNLOAD_WORK/package/bin/panel-install" verify --package-dir "$PANEL_DOWNLOAD_WORK/package" > "$PANEL_DOWNLOAD_WORK/verification.json"
    release_version="$(jq -er '.version' "$PANEL_DOWNLOAD_WORK/verification.json")"
    [[ "$release_version" == "$version" ]] || { echo 'Version du paquet différente de la release.' >&2; return 1; }
    install -d -m 0700 "$cache/packages"
    mv -- "$PANEL_DOWNLOAD_WORK/package" "$package"
  fi
  "$package/bin/panel-install" verify --package-dir "$package" > /dev/null
  printf '%s\n' "$version" > "$PANEL_DOWNLOAD_WORK/selected-version"
  mv -- "$PANEL_DOWNLOAD_WORK/selected-version" "$cache/selected-version"
  printf '%s\n' 'Paquet vérifié. Préparation du serveur et accès au wizard…'
  # Experimental prereleases require an explicit opt-in at the product
  # installer boundary. The public downloader has already selected that
  # prerelease, so carry the opt-in through automatically for a normal install.
  if [[ "$version" == *-experimental.* && " ${installer_arguments[*]} " != *" --experimental "* ]]; then
    installer_arguments=(--experimental "${installer_arguments[@]}")
  fi
  bash "$package/install.sh" "${installer_arguments[@]}"
  rm -rf -- "$PANEL_DOWNLOAD_WORK"
  PANEL_DOWNLOAD_WORK=''
  trap - EXIT
  exec 9>&-
}

if [[ "${BASH_SOURCE[0]:-$0}" == "$0" ]]; then
  panel_main "$@"
fi
