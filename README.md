# Gestor de maquinas virtuales con QEMU

Script en bash para gestionar maquinas virtuales usando QEMU. Permite crear VMs a partir de imagenes `.iso`, listar las VMs creadas, e iniciarlas, detenerlas o eliminarlas.

## Requisitos

- `qemu-system-x86_64` (paquete `qemu-system-x86`)
- `qemu-img` (paquete `qemu-utils`)
- bash >= 4
- Un entorno grafico (GTK/SDL) para la ventana de la VM

En Debian/Ubuntu:

```bash
sudo apt install qemu-system-x86 qemu-utils
```

## Estructura de datos

Todo se guarda en la carpeta `vms/` junto al script:

```
vms/
├── isos/    # imagenes .iso
├── disks/   # discos .qcow2
├── vms/     # configuracion por VM (un .cfg por maquina)
└── run/     # archivos .pid de las VMs en ejecucion
```

## Uso

| Comando | Descripcion |
|---|---|
| `./vm-manager.sh create` | Crea una VM nueva: elige ISO, parametros, crea el disco y la arranca |
| `./vm-manager.sh list` | Lista las VMs creadas con specs y estado |
| `./vm-manager.sh start <nombre>` | Inicia una VM existente |
| `./vm-manager.sh stop <nombre>` | Detiene una VM en ejecucion |
| `./vm-manager.sh delete <nombre>` | Borra configuracion y disco de una VM |

## Flujo del comando `create`

1. Verifica que QEMU este instalado.
2. Crea la estructura de carpetas si no existe.
3. Lista las imagenes `.iso` de `vms/isos/` y permite elegir una, o copiar una nueva a esa carpeta.
4. Pide los parametros: nombre de la VM, RAM (MB), numero de vCPUs y tamano del disco (GB).
5. Crea el disco con `qemu-img create -f qcow2`.
6. Guarda la configuracion en `vms/vms/<nombre>.cfg`.
7. Arranca la VM en una ventana grafica.

## Formato de configuracion

Cada VM se describe con un archivo de texto plano editable a mano:

```
NAME=debian12
ISO=debian-12.iso
RAM=2048
CPUS=2
DISK=debian12.qcow2
```

## Comando QEMU utilizado

Al iniciar una VM el script ejecuta:

```bash
qemu-system-x86_64 \
    -name <nombre> \
    -m <ram_mb> \
    -smp <vcpus> \
    -drive file=vms/disks/<nombre>.qcow2,format=qcow2,if=virtio \
    -cdrom vms/isos/<iso> \
    -boot d \
    -netdev user,id=n0 \
    -device virtio-net-pci,netdev=n0 \
    -display gtk \
    -daemonize \
    -pidfile vms/run/<nombre>.pid
```

| Flag | Funcion |
|---|---|
| `-m` / `-smp` | RAM y numero de vCPUs |
| `-drive ... if=virtio` | Disco con driver virtio (mas rapido) |
| `-cdrom` + `-boot d` | Monta la ISO y arranca desde el CD |
| `-netdev user` | Red emulada con salida NAT |
| `-display gtk` | Ventana grafica |
| `-daemonize` / `-pidfile` | Corre en segundo plano y guarda el PID para `stop` |

## Notas y limitaciones

- El nombre de la VM solo admite letras, numeros y guiones (sin espacios).
- No se pueden crear dos VMs con el mismo nombre.
- Antes de iniciar se valida que existan la ISO y el disco.
- La VM arranca siempre desde la ISO (`-boot d`); si ya tiene un sistema instalado, la ISO puede retirarse de la config.
- `delete` pide confirmacion y detiene la VM si esta corriendo.
