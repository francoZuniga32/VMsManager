#!/usr/bin/env bash
set -euo pipefail

# Gestor de maquinas virtuales con QEMU
# Uso: ./vm-manager.sh {create|list|start|stop|delete} [nombre]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VMS_DIR="$SCRIPT_DIR/vms"
ISO_DIR="$VMS_DIR/isos"
DISK_DIR="$VMS_DIR/disks"
CFG_DIR="$VMS_DIR/vms"
PID_DIR="$VMS_DIR/run"

check_prereqs() {
    if ! command -v qemu-system-x86_64 >/dev/null 2>&1; then
        echo "ERROR: qemu-system-x86_64 no esta instalado."
        echo "       Instalalo con: sudo apt install qemu-system-x86"
        exit 1
    fi
    if ! command -v qemu-img >/dev/null 2>&1; then
        echo "ERROR: qemu-img no esta instalado."
        echo "       Instalalo con: sudo apt install qemu-utils"
        exit 1
    fi
}

ensure_dirs() {
    mkdir -p "$ISO_DIR" "$DISK_DIR" "$CFG_DIR" "$PID_DIR"
}

cfg_path() { echo "$CFG_DIR/$1.cfg"; }
pid_path() { echo "$PID_DIR/$1.pid"; }
disk_path() { echo "$DISK_DIR/$1.qcow2"; }

is_running() {
    local pid_file pid
    pid_file="$(pid_path "$1")"
    [[ -f "$pid_file" ]] || return 1
    pid="$(cat "$pid_file")"
    [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null
}

list_isos() {
    local iso
    while IFS= read -r iso; do
        echo "$iso"
    done < <(find "$ISO_DIR" -maxdepth 1 -iname '*.iso' -printf '%f\n' 2>/dev/null | sort)
}

pick_iso() {
    local isos=() iso index choice
    mapfile -t isos < <(list_isos)
    if [[ "${#isos[@]}" -eq 0 ]]; then
        echo "No hay imagenes .iso en $ISO_DIR"
        echo "Sugerencia: coloca un .iso ahi o usa la opcion de copiar."
        echo
        read -r -p "Queres copiar una ISO nueva a la carpeta? (s/N): " ans
        if [[ "${ans,,}" == "s" ]]; then
            copy_iso
            mapfile -t isos < <(list_isos)
        fi
        if [[ "${#isos[@]}" -eq 0 ]]; then
            echo "ERROR: se necesita al menos una imagen .iso para crear la VM."
            exit 1
        fi
    fi
    echo "Imagenes .iso disponibles:"
    echo "  0) Copiar una ISO nueva a la carpeta"
    for index in "${!isos[@]}"; do
        echo "  $((index + 1))) ${isos[$index]}"
    done
    echo
    while :; do
        read -r -p "Elegi una imagen [1-${#isos[@]}] (0 para copiar): " choice
        if [[ "$choice" == "0" ]]; then
            copy_iso
            mapfile -t isos < <(list_isos)
            echo "  $((index + 1))) ${isos[$index]}" >/dev/null
            continue
        fi
        if [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= ${#isos[@]} )); then
            ISO_NAME="${isos[$((choice - 1))]}"
            return
        fi
        echo "Opcion invalida."
    done
}

copy_iso() {
    local src
    read -r -p "Ruta del archivo .iso a copiar: " src
    [[ -f "$src" ]] || { echo "ERROR: archivo no encontrado: $src"; exit 1; }
    cp "$src" "$ISO_DIR/"
    echo "ISO copiada a $ISO_DIR"
}

create_vm() {
    check_prereqs
    ensure_dirs
    pick_iso

    local name ram cpus disk_size
    while :; do
        read -r -p "Nombre de la VM (solo letras, numeros, guiones): " name
        if [[ "$name" =~ ^[a-zA-Z0-9_-]+$ ]]; then
            break
        fi
        echo "Nombre invalido."
    done
    if [[ -f "$(cfg_path "$name")" ]]; then
        echo "ERROR: ya existe una VM llamada '$name'."
        exit 1
    fi

    read -r -p "RAM en MB [2048]: " ram
    ram="${ram:-2048}"
    [[ "$ram" =~ ^[0-9]+$ ]] || { echo "ERROR: RAM invalida."; exit 1; }

    read -r -p "Numero de vCPUs [2]: " cpus
    cpus="${cpus:-2}"
    [[ "$cpus" =~ ^[0-9]+$ ]] || { echo "ERROR: vCPUs invalido."; exit 1; }

    read -r -p "Tamano de disco en GB [20]: " disk_size
    disk_size="${disk_size:-20}"
    [[ "$disk_size" =~ ^[0-9]+$ ]] || { echo "ERROR: tamano de disco invalido."; exit 1; }

    echo "> Creando disco ${name}.qcow2 (${disk_size}G)..."
    qemu-img create -f qcow2 "$(disk_path "$name")" "${disk_size}G"

    cat > "$(cfg_path "$name")" <<EOF
NAME=$name
ISO=$ISO_NAME
RAM=$ram
CPUS=$cpus
DISK=$name.qcow2
EOF

    echo "> Configuracion guardada en $(cfg_path "$name")"
    echo "> Arrancando la VM..."
    start_vm "$name"
}

list_vms() {
    local cfg name ram cpus iso disk status
    printf '%-20s %-8s %-6s %-18s %-20s %s\n' "NOMBRE" "RAM(MB)" "VCPUS" "DISCO" "ISO" "ESTADO"
    for cfg in "$CFG_DIR"/*.cfg; do
        [[ -f "$cfg" ]] || continue
        source "$cfg"
        if is_running "$NAME"; then status="corriendo"; else status="parada"; fi
        printf '%-20s %-8s %-6s %-18s %-20s %s\n' "$NAME" "$RAM" "$CPUS" "$DISK" "$ISO" "$status"
    done
}

start_vm() {
    check_prereqs
    local name="$1"
    local cfg
    cfg="$(cfg_path "$name")"
    [[ -f "$cfg" ]] || { echo "ERROR: no existe la VM '$name'."; exit 1; }
    source "$cfg"

    if is_running "$name"; then
        echo "ERROR: la VM '$name' ya esta corriendo."
        exit 1
    fi
    local iso_path="$ISO_DIR/$ISO"
    [[ -f "$iso_path" ]] || { echo "ERROR: no se encuentra la ISO '$ISO' en $ISO_DIR."; exit 1; }
    local disk
    disk="$(disk_path "$name")"
    [[ -f "$disk" ]] || { echo "ERROR: no se encuentra el disco '$DISK'."; exit 1; }

    echo "> Iniciando '$name' (${RAM}MB, ${CPUS} vCPU)..."
    qemu-system-x86_64 \
        -name "$name" \
        -m "$RAM" \
        -smp "$CPUS" \
        -drive file="$disk",format=qcow2,if=virtio \
        -cdrom "$iso_path" \
        -boot d \
        -netdev user,id=n0 \
        -device virtio-net-pci,netdev=n0 \
        -display gtk \
        -daemonize \
        -pidfile "$(pid_path "$name")"
    echo "> VM '$name' en marcha (ventana grafica)."
}

stop_vm() {
    local name="$1" pid_file pid
    cfg="$(cfg_path "$name")"
    [[ -f "$cfg" ]] || { echo "ERROR: no existe la VM '$name'."; exit 1; }
    pid_file="$(pid_path "$name")"
    if is_running "$name"; then
        pid="$(cat "$pid_file")"
        echo "> Deteniendo VM '$name' (pid $pid)..."
        kill "$pid"
        rm -f "$pid_file"
        echo "> Detenida."
    else
        echo "La VM '$name' no esta corriendo."
        rm -f "$pid_file"
    fi
}

delete_vm() {
    local name="$1" cfg disk
    cfg="$(cfg_path "$name")"
    [[ -f "$cfg" ]] || { echo "ERROR: no existe la VM '$name'."; exit 1; }
    disk="$(disk_path "$name")"
    echo "Se eliminara la VM '$name'."
    echo "  - Config: $cfg"
    [[ -f "$disk" ]] && echo "  - Disco:  $disk"
    read -r -p "Confirmar? (s/N): " ans
    if [[ "${ans,,}" != "s" ]]; then
        echo "Cancelado."
        return
    fi
    if is_running "$name"; then
        stop_vm "$name"
    fi
    rm -f "$cfg" "$disk" "$(pid_path "$name")"
    echo "> VM '$name' eliminada."
}

usage() {
    cat <<EOF
Uso: ./vm-manager.sh <comando> [nombre]

Comandos:
  create                Crear una VM nueva (elige ISO, parametros y arranca)
  list                  Listar las VMs creadas con su estado
  start <nombre>        Iniciar una VM existente
  stop <nombre>         Detener una VM en ejecucion
  delete <nombre>       Borrar configuracion y disco de una VM

Directorios:
  $ISO_DIR    imagenes .iso
  $DISK_DIR   discos .qcow2
  $CFG_DIR    archivos de configuracion por VM
EOF
}

case "${1:-}" in
    create)  create_vm ;;
    list)    check_prereqs; ensure_dirs; list_vms ;;
    start)   [[ $# -eq 2 ]] || { echo "ERROR: falta el nombre de la VM."; exit 1; }; ensure_dirs; start_vm "$2" ;;
    stop)    [[ $# -eq 2 ]] || { echo "ERROR: falta el nombre de la VM."; exit 1; }; stop_vm "$2" ;;
    delete)  [[ $# -eq 2 ]] || { echo "ERROR: falta el nombre de la VM."; exit 1; }; delete_vm "$2" ;;
    *)       usage ;;
esac
