#!/bin/bash

# Check if the script is run as root
if [[ $EUID -ne 0 ]]; then
   echo "This script must be run as root"
   sleep 1
   exit 1
fi

# ============================================================
# Editable defaults
# ============================================================
TOKEN="Reza"
TRANSPORT="wssmux"
KEEPALIVE=75
HEARTBEAT=40
CHANNEL_SIZE=2048
MUX_CON=128
MUX_VERSION=2
MUX_FRAMESIZE=32768
MUX_RECVBUF=8388608
MUX_STREAMBUF=65536
INSTALL_DIR="/usr/local/bin/backhaul"
CONFIG_DIR="/etc/backhaul"
SERVICE_DIR="/etc/systemd/system"
# ============================================================

# Color codes
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
CYAN='\e[36m'
MAGENTA='\e[95m'
BLUE='\033[0;34m'
NC='\033[0m'

press_key() {
    read -p "Press any key to continue..."
}

colorize() {
    local color="$1"
    local text="$2"
    local style="${3:-normal}"

    local black="\033[30m"
    local red="\033[31m"
    local green="\033[32m"
    local yellow="\033[33m"
    local blue="\033[34m"
    local magenta="\033[35m"
    local cyan="\033[36m"
    local white="\033[37m"
    local reset="\033[0m"
    local normal="\033[0m"
    local bold="\033[1m"
    local underline="\033[4m"

    local color_code
    case $color in
        black) color_code=$black ;;
        red) color_code=$red ;;
        green) color_code=$green ;;
        yellow) color_code=$yellow ;;
        blue) color_code=$blue ;;
        magenta) color_code=$magenta ;;
        cyan) color_code=$cyan ;;
        white) color_code=$white ;;
        *) color_code=$reset ;;
    esac

    local style_code
    case $style in
        bold) style_code=$bold ;;
        underline) style_code=$underline ;;
        normal | *) style_code=$normal ;;
    esac

    echo -e "${style_code}${color_code}${text}${reset}"
}

# ============================================================
# Prerequisites
# ============================================================
install_prerequisites() {
    for pkg in curl wget tar openssl; do
        if ! command -v "$pkg" &>/dev/null; then
            echo -e "${YELLOW}Installing $pkg...${NC}"
            apt-get update -y >/dev/null 2>&1
            apt-get install -y "$pkg" >/dev/null 2>&1
        fi
    done
}

# ============================================================
# Download backhaul binary
# ============================================================
download_backhaul() {
    local silent="${1:-}"

    if [[ -f "$INSTALL_DIR/backhaul" ]]; then
        if [[ "$silent" == "verbose" ]]; then
            echo
            colorize green "Backhaul binary is already installed." bold
            sleep 1
        fi
        return 0
    fi

    mkdir -p "$INSTALL_DIR" "$CONFIG_DIR"

    ARCH=$(uname -m)
    case "$ARCH" in
        x86_64)  BH_ARCH="amd64" ;;
        aarch64|arm64) BH_ARCH="arm64" ;;
        *) colorize red "Unsupported architecture: $ARCH"; sleep 1; return 1 ;;
    esac

    echo
    colorize cyan "Downloading Backhaul binary..." bold
    sleep 1

    DL_URL=$(curl -s https://api.github.com/repos/Musixal/Backhaul/releases/latest \
        | grep "browser_download_url" \
        | grep "linux_${BH_ARCH}.tar.gz" \
        | cut -d '"' -f 4 | head -n1)

    if [[ -z "$DL_URL" ]]; then
        colorize red "Could not find download URL. Check your internet connection."
        sleep 1
        return 1
    fi

    TMP_TAR="/tmp/backhaul_${BH_ARCH}.tar.gz"
    wget -q -O "$TMP_TAR" "$DL_URL"
    tar -xzf "$TMP_TAR" -C "$INSTALL_DIR"
    chmod +x "$INSTALL_DIR/backhaul"
    rm -f "$TMP_TAR"
    colorize green "Backhaul binary installed successfully." bold
    sleep 1
}

# ============================================================
# TLS certificate (server side only)
# ============================================================
generate_tls_cert() {
    if [[ ! -f "$CONFIG_DIR/server.crt" ]]; then
        colorize cyan "Generating self-signed TLS certificate..." bold
        mkdir -p "$CONFIG_DIR"
        openssl genpkey -algorithm RSA -out "$CONFIG_DIR/server.key" -pkeyopt rsa_keygen_bits:2048 >/dev/null 2>&1
        openssl req -new -key "$CONFIG_DIR/server.key" -out "$CONFIG_DIR/server.csr" \
            -subj "/C=US/ST=California/L=SanFrancisco/O=Backhaul/CN=server.com" >/dev/null 2>&1
        openssl x509 -req -in "$CONFIG_DIR/server.csr" -signkey "$CONFIG_DIR/server.key" \
            -out "$CONFIG_DIR/server.crt" -days 3650 >/dev/null 2>&1
        colorize green "TLS certificate generated." bold
    fi
}

# ============================================================
# Display ASCII logo
# ============================================================
display_logo() {
    echo -e "${CYAN}"
    cat << "EOF"
  _               _    _                _   
 | |__   __ _  __| |__| |__   __ _ _  _| |  
 | '_ \ / _` |/ _| / /| '_ \ / _` | || | |  
 | |_) | (_| | (_|  < | | | | (_| | || | |  
 |_.__/ \__,_|\__|_\_\|_| |_|\__,_|\__,_|_|  
EOF
    echo -e "${NC}${GREEN}"
    echo -e "Version: ${YELLOW}v1.0${GREEN}"
    echo -e "Transport: ${YELLOW}${TRANSPORT}${GREEN}  |  Token: ${YELLOW}${TOKEN}${NC}"
}

# ============================================================
# Display binary status
# ============================================================
display_binary_status() {
    echo -e "\e[93m═════════════════════════════════════════════\e[0m"
    if [[ -f "$INSTALL_DIR/backhaul" ]]; then
        echo -e "${CYAN}Backhaul Binary:${NC} ${GREEN}Installed${NC}"
    else
        echo -e "${CYAN}Backhaul Binary:${NC} ${RED}Not installed${NC}"
    fi
    echo -e "\e[93m═════════════════════════════════════════════\e[0m"
}

# ============================================================
# Validate port
# ============================================================
check_port_in_use() {
    local PORT=$1
    if ss -tlnp "sport = :$PORT" 2>/dev/null | grep -q "$PORT"; then
        return 0
    fi
    return 1
}

# ============================================================
# IRAN server configuration
# ============================================================
iran_server_configuration() {
    clear
    colorize cyan "Configuring IRAN (Server)" bold
    echo

    # Tunnel port
    while true; do
        echo -ne "[*] Tunnel port: "
        read -r TUNNEL_PORT
        if [[ "$TUNNEL_PORT" =~ ^[0-9]+$ ]] && [ "$TUNNEL_PORT" -gt 22 ] && [ "$TUNNEL_PORT" -le 65535 ]; then
            if check_port_in_use "$TUNNEL_PORT"; then
                colorize red "Port $TUNNEL_PORT is already in use."
            else
                break
            fi
        else
            colorize red "Please enter a valid port number between 23 and 65535."
        fi
    done

    # Forward port = tunnel port + 1
    FORWARD_PORT=$((TUNNEL_PORT + 1))

    mkdir -p "$CONFIG_DIR"
    generate_tls_cert

    CONFIG_FILE="$CONFIG_DIR/backhaul-iran${TUNNEL_PORT}.toml"

    cat > "$CONFIG_FILE" <<EOF
[server]
bind_addr = "0.0.0.0:${TUNNEL_PORT}"
transport = "${TRANSPORT}"
token = "${TOKEN}"
keepalive_period = ${KEEPALIVE}
nodelay = true
heartbeat = ${HEARTBEAT}
channel_size = ${CHANNEL_SIZE}
mux_con = ${MUX_CON}
mux_version = ${MUX_VERSION}
mux_framesize = ${MUX_FRAMESIZE}
mux_recievebuffer = ${MUX_RECVBUF}
mux_streambuffer = ${MUX_STREAMBUF}
tls_cert = "${CONFIG_DIR}/server.crt"
tls_key = "${CONFIG_DIR}/server.key"
sniffer = false
web_port = 0
log_level = "info"

ports = [
  "${FORWARD_PORT}"
]
EOF

    # systemd service
    SERVICE_NAME="backhaul-iran${TUNNEL_PORT}"
    cat > "${SERVICE_DIR}/${SERVICE_NAME}.service" <<EOF
[Unit]
Description=Backhaul IRAN Tunnel - port ${TUNNEL_PORT}
After=network.target

[Service]
Type=simple
ExecStart=${INSTALL_DIR}/backhaul -c ${CONFIG_FILE}
Restart=always
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload >/dev/null 2>&1
    if systemctl enable --now "${SERVICE_NAME}.service" >/dev/null 2>&1; then
        echo
        colorize green "IRAN service on port $TUNNEL_PORT started and enabled on boot." bold
        colorize yellow "Forward port (local ↔ remote): $FORWARD_PORT"
    else
        colorize red "Failed to start service. Check: journalctl -u ${SERVICE_NAME} -f"
        return 1
    fi

    echo
    colorize green "IRAN server configuration completed successfully." bold
}

# ============================================================
# KHAREJ client configuration
# ============================================================
kharej_server_configuration() {
    clear
    colorize cyan "Configuring KHAREJ (Client)" bold
    echo

    # Iran IP
    while true; do
        echo -ne "[*] IRAN server IP address: "
        read -r IRAN_IP
        if [[ -n "$IRAN_IP" ]]; then
            break
        else
            colorize red "IP address cannot be empty."
        fi
    done

    echo

    # Tunnel port
    while true; do
        echo -ne "[*] Tunnel port: "
        read -r TUNNEL_PORT
        if [[ "$TUNNEL_PORT" =~ ^[0-9]+$ ]] && [ "$TUNNEL_PORT" -gt 22 ] && [ "$TUNNEL_PORT" -le 65535 ]; then
            break
        else
            colorize red "Please enter a valid port number between 23 and 65535."
        fi
    done

    mkdir -p "$CONFIG_DIR"
    CONFIG_FILE="$CONFIG_DIR/backhaul-kharej${TUNNEL_PORT}.toml"

    cat > "$CONFIG_FILE" <<EOF
[client]
remote_addr = "${IRAN_IP}:${TUNNEL_PORT}"
edge_ip = ""
transport = "${TRANSPORT}"
token = "${TOKEN}"
connection_pool = 8
aggressive_pool = false
keepalive_period = ${KEEPALIVE}
dial_timeout = 10
nodelay = true
retry_interval = 3
mux_version = ${MUX_VERSION}
mux_framesize = ${MUX_FRAMESIZE}
mux_recievebuffer = ${MUX_RECVBUF}
mux_streambuffer = ${MUX_STREAMBUF}
sniffer = false
web_port = 0
log_level = "info"
EOF

    # systemd service
    SERVICE_NAME="backhaul-kharej${TUNNEL_PORT}"
    cat > "${SERVICE_DIR}/${SERVICE_NAME}.service" <<EOF
[Unit]
Description=Backhaul KHAREJ Tunnel - port ${TUNNEL_PORT}
After=network.target

[Service]
Type=simple
ExecStart=${INSTALL_DIR}/backhaul -c ${CONFIG_FILE}
Restart=always
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload >/dev/null 2>&1
    if systemctl enable --now "${SERVICE_NAME}.service" >/dev/null 2>&1; then
        echo
        colorize green "KHAREJ service on port $TUNNEL_PORT started and enabled on boot." bold
        colorize yellow "Connecting to IRAN: ${IRAN_IP}:${TUNNEL_PORT}"
    else
        colorize red "Failed to start service. Check: journalctl -u ${SERVICE_NAME} -f"
        return 1
    fi

    echo
    colorize green "KHAREJ client configuration completed successfully." bold
}

# ============================================================
# Configure new tunnel (menu wrapper)
# ============================================================
configure_tunnel() {
    if [[ ! -f "$INSTALL_DIR/backhaul" ]]; then
        echo
        colorize red "Backhaul binary not found. Install it first (option 5)." bold
        echo
        press_key
        return 1
    fi

    clear
    colorize green "Select server role:" bold
    echo
    colorize green "1) Configure for IRAN server" bold
    colorize magenta "2) Configure for KHAREJ server" bold
    echo
    read -p "Enter your choice: " configure_choice
    case "$configure_choice" in
        1) iran_server_configuration ;;
        2) kharej_server_configuration ;;
        *) colorize red "Invalid option!" && sleep 1 ;;
    esac
    echo
    press_key
}

# ============================================================
# Check tunnel status
# ============================================================
check_tunnel_status() {
    if ! ls "$CONFIG_DIR"/backhaul-*.toml 1>/dev/null 2>&1; then
        echo
        colorize red "No tunnel configs found." bold
        echo
        press_key
        return 1
    fi

    clear
    colorize yellow "Checking all tunnel statuses..." bold
    sleep 1
    echo

    for config_path in "$CONFIG_DIR"/backhaul-iran*.toml; do
        [[ -f "$config_path" ]] || continue
        config_name=$(basename "${config_path%.toml}")
        port="${config_name#backhaul-iran}"
        service_name="${config_name}.service"
        if systemctl is-active --quiet "$service_name"; then
            colorize green "  [RUNNING]  IRAN  - tunnel port: $port"
        else
            colorize red   "  [STOPPED]  IRAN  - tunnel port: $port"
        fi
    done

    for config_path in "$CONFIG_DIR"/backhaul-kharej*.toml; do
        [[ -f "$config_path" ]] || continue
        config_name=$(basename "${config_path%.toml}")
        port="${config_name#backhaul-kharej}"
        service_name="${config_name}.service"
        if systemctl is-active --quiet "$service_name"; then
            colorize green "  [RUNNING]  KHAREJ - tunnel port: $port"
        else
            colorize red   "  [STOPPED]  KHAREJ - tunnel port: $port"
        fi
    done

    echo
    press_key
}

# ============================================================
# Tunnel management menu
# ============================================================
tunnel_management() {
    if ! ls "$CONFIG_DIR"/backhaul-*.toml 1>/dev/null 2>&1; then
        echo
        colorize red "No tunnel configs found." bold
        echo
        press_key
        return 1
    fi

    clear
    colorize cyan "List of existing tunnels:" bold
    echo

    local index=1
    declare -a configs

    for config_path in "$CONFIG_DIR"/backhaul-iran*.toml; do
        [[ -f "$config_path" ]] || continue
        port=$(basename "${config_path%.toml}")
        port="${port#backhaul-iran}"
        configs+=("$config_path")
        echo -e "${MAGENTA}${index}${NC}) ${GREEN}IRAN${NC}   - Tunnel port: ${YELLOW}${port}${NC}"
        ((index++))
    done

    for config_path in "$CONFIG_DIR"/backhaul-kharej*.toml; do
        [[ -f "$config_path" ]] || continue
        port=$(basename "${config_path%.toml}")
        port="${port#backhaul-kharej}"
        configs+=("$config_path")
        echo -e "${MAGENTA}${index}${NC}) ${MAGENTA}KHAREJ${NC} - Tunnel port: ${YELLOW}${port}${NC}"
        ((index++))
    done

    echo
    echo -ne "Enter your choice (0 to return): "
    read choice

    if (( choice == 0 )); then return; fi

    while ! [[ "$choice" =~ ^[0-9]+$ ]] || (( choice < 1 || choice > ${#configs[@]} )); do
        colorize red "Invalid choice. Please enter a number between 1 and ${#configs[@]}." bold
        echo
        echo -ne "Enter your choice (0 to return): "
        read choice
        if (( choice == 0 )); then return; fi
    done

    selected_config="${configs[$((choice - 1))]}"
    config_name=$(basename "${selected_config%.toml}")
    service_name="${config_name}.service"

    clear
    colorize cyan "Manage: $config_name" bold
    echo
    colorize red    "1) Remove this tunnel"
    colorize yellow "2) Restart this tunnel"
    colorize reset  "3) Add restart timer (systemd)"
    colorize reset  "4) Remove restart timer"
    colorize reset  "5) View service logs"
    colorize reset  "6) View service status"
    echo
    read -p "Enter your choice (0 to return): " action

    case $action in
        1) destroy_tunnel "$selected_config" ;;
        2) restart_service "$service_name" ;;
        3) add_reset_timer "$config_name" "$service_name" ;;
        4) remove_reset_timer "$config_name" "$service_name" ;;
        5) view_service_logs "$service_name" ;;
        6) view_service_status "$service_name" ;;
        0) return ;;
        *) colorize red "Invalid option!" && sleep 1 ;;
    esac
}

# ============================================================
# Destroy a tunnel
# ============================================================
destroy_tunnel() {
    local config_path="$1"
    local config_name
    config_name=$(basename "${config_path%.toml}")
    local service_name="${config_name}.service"
    local service_path="${SERVICE_DIR}/${service_name}"

    echo
    colorize yellow "Are you sure you want to remove tunnel: $config_name? (y/n)"
    read -r confirm
    if [[ "$confirm" != [yY] ]]; then
        colorize yellow "Cancelled."
        echo
        press_key
        return
    fi

    # Remove timer if exists
    remove_reset_timer "$config_name" "$service_name" silent

    # Stop and disable service
    if [[ -f "$service_path" ]]; then
        systemctl disable --now "$service_name" >/dev/null 2>&1
        rm -f "$service_path"
    fi

    # Remove config
    rm -f "$config_path"

    systemctl daemon-reload >/dev/null 2>&1

    echo
    colorize green "Tunnel $config_name removed successfully." bold
    sleep 1
}

# ============================================================
# Restart a service
# ============================================================
restart_service() {
    echo
    local service_name="$1"
    colorize yellow "Restarting $service_name..." bold
    echo
    if systemctl restart "$service_name" 2>/dev/null; then
        colorize green "Service restarted successfully."
    else
        colorize red "Failed to restart service."
    fi
    echo
    press_key
}

# ============================================================
# Add systemd reset timer
# ============================================================
add_reset_timer() {
    local config_name="$1"
    local service_name="$2"
    local timer_name="${config_name}-reset"

    echo
    colorize cyan "Select restart interval:" bold
    echo
    echo "1) Every 30 minutes"
    echo "2) Every 1 hour"
    echo "3) Every 2 hours"
    echo "4) Every 4 hours"
    echo "5) Every 6 hours"
    echo "6) Every 12 hours"
    echo "7) Every 24 hours"
    echo
    read -p "Enter your choice: " time_choice

    local interval
    case $time_choice in
        1) interval="30min" ;;
        2) interval="1h" ;;
        3) interval="2h" ;;
        4) interval="4h" ;;
        5) interval="6h" ;;
        6) interval="12h" ;;
        7) interval="24h" ;;
        *) colorize red "Invalid choice." && sleep 1 && return 1 ;;
    esac

    # Remove existing timer first
    remove_reset_timer "$config_name" "$service_name" silent

    # Reset oneshot service
    cat > "${SERVICE_DIR}/${timer_name}.service" <<EOF
[Unit]
Description=Periodic restart for ${service_name}

[Service]
Type=oneshot
ExecStart=/bin/systemctl restart ${service_name}
EOF

    # Timer unit
    cat > "${SERVICE_DIR}/${timer_name}.timer" <<EOF
[Unit]
Description=Restart timer every ${interval} for ${service_name}

[Timer]
OnBootSec=${interval}
OnUnitActiveSec=${interval}
Unit=${timer_name}.service

[Install]
WantedBy=timers.target
EOF

    systemctl daemon-reload >/dev/null 2>&1
    systemctl enable --now "${timer_name}.timer" >/dev/null 2>&1

    echo
    colorize green "Reset timer (every ${interval}) added for ${service_name}." bold
    sleep 2
}

# ============================================================
# Remove systemd reset timer
# ============================================================
remove_reset_timer() {
    local config_name="$1"
    local service_name="$2"
    local silent="${3:-}"
    local timer_name="${config_name}-reset"

    systemctl disable --now "${timer_name}.timer" >/dev/null 2>&1
    rm -f "${SERVICE_DIR}/${timer_name}.timer" "${SERVICE_DIR}/${timer_name}.service"
    systemctl daemon-reload >/dev/null 2>&1

    if [[ "$silent" != "silent" ]]; then
        echo
        colorize green "Reset timer for ${service_name} removed." bold
        sleep 2
    fi
}

# ============================================================
# View logs / status
# ============================================================
view_service_logs() {
    clear
    journalctl -eu "$1"
}

view_service_status() {
    clear
    systemctl status "$1"
    echo
    press_key
}

# ============================================================
# Remove backhaul binary
# ============================================================
remove_binary() {
    echo

    if ls "$CONFIG_DIR"/backhaul-*.toml 1>/dev/null 2>&1; then
        colorize red "You must remove all tunnels first before removing the binary." bold
        sleep 3
        return 1
    fi

    colorize yellow "Remove Backhaul binary and config directory? (y/n)"
    read -r confirm
    echo
    if [[ "$confirm" == [yY] ]]; then
        rm -rf "$INSTALL_DIR" "$CONFIG_DIR"
        colorize green "Backhaul binary and configs removed." bold
    else
        colorize yellow "Cancelled."
    fi
    echo
    press_key
}

# ============================================================
# Update script itself
# ============================================================
update_script() {
    echo
    SCRIPT_URL="https://raw.githubusercontent.com/Musixal/Backhaul/main/backhaul.sh"
    DEST="/usr/bin/backhaul-manager"

    colorize cyan "Downloading latest version..." bold
    if curl -s -L -o "$DEST" "$SCRIPT_URL" 2>/dev/null; then
        chmod +x "$DEST"
        colorize green "Script updated. Run with: backhaul-manager" bold
    else
        colorize yellow "Could not auto-update. Script URL may differ — update manually." bold
    fi
    echo
    press_key
}

# ============================================================
# Display menu
# ============================================================
display_menu() {
    clear
    display_logo
    display_binary_status
    echo
    colorize green  " 1. Configure a new tunnel (IRAN / KHAREJ)" bold
    colorize red    " 2. Tunnel management menu" bold
    colorize cyan   " 3. Check tunnels status" bold
    echo -e          " 4. Install / verify Backhaul binary"
    echo -e          " 5. Remove Backhaul binary & configs"
    echo -e          " 0. Exit"
    echo
    echo "-------------------------------"
}

read_option() {
    read -p "Enter your choice [0-5]: " choice
    case $choice in
        1) configure_tunnel ;;
        2) tunnel_management ;;
        3) check_tunnel_status ;;
        4) install_prerequisites && download_backhaul "verbose" && press_key ;;
        5) remove_binary ;;
        0) exit 0 ;;
        *) colorize red "Invalid option!" && sleep 1 ;;
    esac
}

# ============================================================
# Bootstrap
# ============================================================
install_prerequisites
download_backhaul

while true; do
    display_menu
    read_option
done
