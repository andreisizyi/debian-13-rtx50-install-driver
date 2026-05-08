# RTX 50 Debian NVIDIA Open Installer

This folder contains a small installer script for bringing up NVIDIA on Debian 13 for GeForce RTX 50 series cards.

It was tested on an RTX 5050 and installs:
- NVIDIA `595.71.05`
- `nvidia-open`
- CUDA repo integration for Debian 13
- the extra `GB202/GB207` firmware workaround needed in this setup

## Usage

Run it from a TTY:

```bash
sudo systemctl isolate multi-user.target
sudo ./install-rtx50-nvidia-open.sh
```

You can preview actions first:

```bash
./install-rtx50-nvidia-open.sh --dry-run
```

## Notes

- This script is aimed at Debian 13 / Trixie.
- It uses the NVIDIA CUDA repository for the driver packages.
- It temporarily pulls `firmware-nvidia-graphics` metadata from Debian `sid` to extract the needed Blackwell firmware files.
- It is written for RTX 50 series cards and is only confirmed on RTX 5050.
