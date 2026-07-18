#!/usr/bin/env bash
# ==============================================================================
# Burp Suite Professional — Desktop Integration Setup Script
# Author  : MrRobotSec
# Purpose : Creates .desktop entry, wrapper script, icon, sudoers rule
#           Compatible with Kali Linux, Ubuntu, Parrot OS
# ==============================================================================

set -euo pipefail

# ─────────────────────────────────────────────
#  ANSI Colors
# ─────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
RESET='\033[0m'

log_info()    { echo -e "${CYAN}[*]${RESET} $*"; }
log_ok()      { echo -e "${GREEN}[+]${RESET} $*"; }
log_warn()    { echo -e "${YELLOW}[!]${RESET} $*"; }
log_error()   { echo -e "${RED}[-]${RESET} $*"; }
log_section() { echo -e "\n${BOLD}${CYAN}══════════════════════════════════════════${RESET}"; echo -e "${BOLD}${CYAN}  $*${RESET}"; echo -e "${BOLD}${CYAN}══════════════════════════════════════════${RESET}"; }

# ─────────────────────────────────────────────
#  CONFIG — Edit these if your paths differ
# ─────────────────────────────────────────────
BURP_DIR="/home/robot/Burpsuite-Professional"
BURP_JAR="${BURP_DIR}/burpsuite_pro_v2026.jar"
LOADER_JAR="${BURP_DIR}/loader.jar"
ICON_PATH="${BURP_DIR}/burpsuite.png"
WRAPPER_SCRIPT="${BURP_DIR}/launch-burp.sh"
DESKTOP_FILE="/usr/share/applications/burpsuite-pro.desktop"
SUDOERS_FILE="/etc/sudoers.d/burpsuite"

# ─────────────────────────────────────────────
#  DETECT OS
# ─────────────────────────────────────────────
detect_os() {
    if [ -f /etc/os-release ]; then
        . /etc/os-release
        OS_ID="${ID}"
        OS_NAME="${PRETTY_NAME}"
    else
        OS_ID="unknown"
        OS_NAME="Unknown OS"
    fi
}

# ─────────────────────────────────────────────
#  DETECT JAVA
# ─────────────────────────────────────────────
detect_java() {
    JAVA_BIN=""

    # Priority: Java 21 (Burp 2026 needs it)
    for candidate in \
        "/usr/lib/jvm/java-21-openjdk-amd64/bin/java" \
        "/usr/lib/jvm/java-21-openjdk/bin/java" \
        "/usr/lib/jvm/java-21/bin/java" \
        "$(which java 2>/dev/null || true)"; do

        if [ -x "${candidate}" ]; then
            VER=$("${candidate}" -version 2>&1 | awk -F '"' '/version/ {print $2}' | cut -d'.' -f1)
            if [ "${VER}" -ge 17 ] 2>/dev/null; then
                JAVA_BIN="${candidate}"
                JAVA_VERSION="${VER}"
                break
            fi
        fi
    done

    if [ -z "${JAVA_BIN}" ]; then
        log_error "No compatible Java (17+) found."
        log_warn  "Install with: sudo apt install -y openjdk-21-jdk"
        exit 1
    fi
}

# ─────────────────────────────────────────────
#  CHECK ROOT
# ─────────────────────────────────────────────
check_root() {
    if [ "$(id -u)" -ne 0 ]; then
        log_error "This script must be run as root: sudo bash $0"
        exit 1
    fi
}

# ─────────────────────────────────────────────
#  VALIDATE BURP FILES
# ─────────────────────────────────────────────
validate_files() {
    local errors=0

    [ -f "${BURP_JAR}" ]   || { log_error "Burp JAR not found: ${BURP_JAR}";   errors=$((errors+1)); }
    [ -f "${LOADER_JAR}" ] || { log_error "Loader JAR not found: ${LOADER_JAR}"; errors=$((errors+1)); }

    if [ "${errors}" -gt 0 ]; then
        log_warn "Fix the paths at the top of this script and re-run."
        exit 1
    fi
}

# ─────────────────────────────────────────────
#  DOWNLOAD ICON
# ─────────────────────────────────────────────
setup_icon() {
    if [ -f "${ICON_PATH}" ]; then
        log_ok "Icon already exists: ${ICON_PATH}"
        return
    fi

    log_info "Downloading Burp Suite icon..."

    # Try multiple sources
    local urls=(
        "https://www.kali.org/tools/burpsuite/images/burpsuite-logo.svg"
        "https://raw.githubusercontent.com/nicholaswilde/homelabwiki/main/docs/assets/logos/burpsuite.png"
    )

    for url in "${urls[@]}"; do
        if wget -q --timeout=10 -O "${ICON_PATH}" "${url}" 2>/dev/null; then
            # If SVG downloaded, convert to PNG using rsvg or inkscape
            if file "${ICON_PATH}" | grep -qi svg; then
                if command -v rsvg-convert &>/dev/null; then
                    rsvg-convert -w 128 -h 128 "${ICON_PATH}" -o "${ICON_PATH}.png" && mv "${ICON_PATH}.png" "${ICON_PATH}"
                elif command -v inkscape &>/dev/null; then
                    inkscape "${ICON_PATH}" --export-png="${ICON_PATH}.png" -w 128 -h 128 && mv "${ICON_PATH}.png" "${ICON_PATH}"
                else
                    # Keep SVG path — desktop files support SVG on most DEs
                    ICON_PATH="${BURP_DIR}/burpsuite.svg"
                    log_warn "SVG icon saved (install librsvg2-bin for PNG conversion)"
                fi
            fi
            log_ok "Icon saved: ${ICON_PATH}"
            return
        fi
    done

    # Fallback: use system icon if available
    for sys_icon in \
        "/usr/share/pixmaps/burpsuite.png" \
        "/usr/share/icons/hicolor/128x128/apps/burpsuite.png"; do
        if [ -f "${sys_icon}" ]; then
            cp "${sys_icon}" "${ICON_PATH}"
            log_ok "System icon copied: ${sys_icon}"
            return
        fi
    done

    log_warn "No icon found — Burp will still launch but won't have an icon."
    log_warn "Place a PNG manually at: ${ICON_PATH}"
    ICON_PATH="utilities-terminal"  # fallback to generic icon
}

# ─────────────────────────────────────────────
#  CREATE WRAPPER SCRIPT
# ─────────────────────────────────────────────
create_wrapper() {
    log_info "Creating launcher wrapper: ${WRAPPER_SCRIPT}"

    cat > "${WRAPPER_SCRIPT}" <<EOF
#!/usr/bin/env bash
# Burp Suite Pro Launcher — auto-generated by burpsuite-setup.sh
# Preserves display environment for GUI rendering under elevated privileges

export DISPLAY="\${DISPLAY:-:0}"
export XAUTHORITY="\${XAUTHORITY:-\$HOME/.Xauthority}"

exec sudo -E \\
  "${JAVA_BIN}" \\
  --add-opens=java.desktop/javax.swing=ALL-UNNAMED \\
  --add-opens=java.base/java.lang=ALL-UNNAMED \\
  --add-opens=java.base/jdk.internal.org.objectweb.asm=ALL-UNNAMED \\
  --add-opens=java.base/jdk.internal.org.objectweb.asm.tree=ALL-UNNAMED \\
  --add-opens=java.base/jdk.internal.org.objectweb.asm.Opcodes=ALL-UNNAMED \\
  -javaagent:"${LOADER_JAR}" \\
  -noverify \\
  -jar "${BURP_JAR}" "\$@"
EOF

    chmod +x "${WRAPPER_SCRIPT}"
    log_ok "Wrapper script created and made executable."
}

# ─────────────────────────────────────────────
#  SUDOERS RULE — passwordless for java only
# ─────────────────────────────────────────────
create_sudoers() {
    local REAL_USER="${SUDO_USER:-robot}"

    log_info "Creating sudoers rule for: ${REAL_USER}"

    cat > "${SUDOERS_FILE}" <<EOF
# Burp Suite Professional — allow passwordless launch
# Generated by burpsuite-setup.sh — MrRobotSec
${REAL_USER} ALL=(ALL) NOPASSWD: ${JAVA_BIN}
EOF

    chmod 440 "${SUDOERS_FILE}"

    # Validate sudoers syntax before finalizing
    if visudo -c -f "${SUDOERS_FILE}" &>/dev/null; then
        log_ok "Sudoers rule created: ${SUDOERS_FILE}"
    else
        log_error "Sudoers file syntax error — removing to prevent lockout."
        rm -f "${SUDOERS_FILE}"
        exit 1
    fi
}

# ─────────────────────────────────────────────
#  CREATE DESKTOP ENTRY
# ─────────────────────────────────────────────
create_desktop_entry() {
    log_info "Creating .desktop entry: ${DESKTOP_FILE}"

    cat > "${DESKTOP_FILE}" <<EOF
[Desktop Entry]
Version=1.0
Type=Application
Name=Burp Suite Professional
GenericName=Web Security Testing
Comment=Advanced web application security testing platform
Exec=${WRAPPER_SCRIPT}
Icon=${ICON_PATH}
Terminal=false
StartupNotify=true
StartupWMClass=burp-StartBurp
Categories=Network;Security;WebDevelopment;
Keywords=burp;proxy;web;pentest;security;vapt;appsec;
EOF

    chmod 644 "${DESKTOP_FILE}"
    log_ok ".desktop entry created."
}

# ─────────────────────────────────────────────
#  UPDATE DESKTOP DATABASE
# ─────────────────────────────────────────────
update_db() {
    log_info "Updating desktop application database..."
    update-desktop-database /usr/share/applications/ 2>/dev/null || true

    # Also update icon cache if gtk-update-icon-cache is available
    if command -v gtk-update-icon-cache &>/dev/null; then
        gtk-update-icon-cache -f /usr/share/icons/hicolor 2>/dev/null || true
    fi

    log_ok "Desktop database updated."
}

# ─────────────────────────────────────────────
#  VERIFY SETUP
# ─────────────────────────────────────────────
verify_setup() {
    log_section "Verification"
    local ok=true

    check_item() {
        if [ -f "$1" ] || [ -x "$1" ]; then
            log_ok "$2"
        else
            log_error "$2 — NOT FOUND: $1"
            ok=false
        fi
    }

    check_item "${WRAPPER_SCRIPT}"  "Wrapper script"
    check_item "${DESKTOP_FILE}"    "Desktop entry"
    check_item "${SUDOERS_FILE}"    "Sudoers rule"

    if [ "${ICON_PATH}" != "utilities-terminal" ]; then
        check_item "${ICON_PATH}" "Icon file"
    fi

    if $ok; then
        log_ok "All components installed successfully."
    else
        log_warn "Some components missing — re-run the script."
    fi
}

# ─────────────────────────────────────────────
#  PRINT SUMMARY
# ─────────────────────────────────────────────
print_summary() {
    local REAL_USER="${SUDO_USER:-robot}"
    echo ""
    echo -e "${BOLD}${GREEN}╔══════════════════════════════════════════════╗${RESET}"
    echo -e "${BOLD}${GREEN}║     Burp Suite Pro — Setup Complete          ║${RESET}"
    echo -e "${BOLD}${GREEN}╚══════════════════════════════════════════════╝${RESET}"
    echo ""
    echo -e "  ${BOLD}OS Detected   :${RESET} ${OS_NAME}"
    echo -e "  ${BOLD}Java Binary   :${RESET} ${JAVA_BIN} (v${JAVA_VERSION})"
    echo -e "  ${BOLD}Burp JAR      :${RESET} ${BURP_JAR}"
    echo -e "  ${BOLD}Loader JAR    :${RESET} ${LOADER_JAR}"
    echo -e "  ${BOLD}Wrapper Script:${RESET} ${WRAPPER_SCRIPT}"
    echo -e "  ${BOLD}Desktop Entry :${RESET} ${DESKTOP_FILE}"
    echo -e "  ${BOLD}Sudoers Rule  :${RESET} ${SUDOERS_FILE}"
    echo -e "  ${BOLD}Icon          :${RESET} ${ICON_PATH}"
    echo ""
    echo -e "  ${CYAN}How to launch:${RESET}"
    echo -e "  → Search 'Burp' in application menu and click"
    echo -e "  → Or run: ${WRAPPER_SCRIPT}"
    echo -e "  → Or run: bash ${WRAPPER_SCRIPT}"
    echo ""
    echo -e "  ${YELLOW}Note:${RESET} First launch may take 10–20 seconds (JVM warmup)"
    echo ""
}

# ─────────────────────────────────────────────
#  UNINSTALL MODE
# ─────────────────────────────────────────────
uninstall() {
    log_section "Uninstalling Burp Suite Desktop Integration"
    rm -f "${DESKTOP_FILE}"   && log_ok "Removed: ${DESKTOP_FILE}"
    rm -f "${WRAPPER_SCRIPT}" && log_ok "Removed: ${WRAPPER_SCRIPT}"
    rm -f "${SUDOERS_FILE}"   && log_ok "Removed: ${SUDOERS_FILE}"
    update-desktop-database /usr/share/applications/ 2>/dev/null || true
    log_ok "Uninstall complete."
    exit 0
}

# ─────────────────────────────────────────────
#  MAIN
# ─────────────────────────────────────────────
main() {
    clear
    echo -e "${BOLD}${RED}"
    echo "  ██████╗ ██╗   ██╗██████╗ ██████╗ "
    echo "  ██╔══██╗██║   ██║██╔══██╗██╔══██╗"
    echo "  ██████╔╝██║   ██║██████╔╝██████╔╝"
    echo "  ██╔══██╗██║   ██║██╔══██╗██╔═══╝ "
    echo "  ██████╔╝╚██████╔╝██║  ██║██║     "
    echo "  ╚═════╝  ╚═════╝ ╚═╝  ╚═╝╚═╝     "
    echo -e "${RESET}${CYAN}  Burp Suite Pro — Desktop Setup by MrRobotSec${RESET}"
    echo ""

    # Handle --uninstall flag
    if [[ "${1:-}" == "--uninstall" ]]; then
        check_root
        uninstall
    fi

    check_root
    detect_os
    log_section "System Info"
    log_info "OS: ${OS_NAME}"

    detect_java
    log_ok "Java found: ${JAVA_BIN} (v${JAVA_VERSION})"

    log_section "Validating Burp Files"
    validate_files
    log_ok "Burp JAR: ${BURP_JAR}"
    log_ok "Loader JAR: ${LOADER_JAR}"

    log_section "Setting Up Icon"
    setup_icon

    log_section "Creating Launcher"
    create_wrapper

    log_section "Configuring Sudoers"
    create_sudoers

    log_section "Creating Desktop Entry"
    create_desktop_entry

    log_section "Updating Desktop DB"
    update_db

    verify_setup
    print_summary
}

main "$@"
