# nvdriver for Unraid

An Unraid 7.4+ plugin that adds **Settings → User Utilities → nvdriver**. It installs
[nvdriver](https://github.com/nvdriver/nvdriver), an open source kernel module for NVIDIA GPUs,
switches between it and the stock driver, and keeps it up to date.

**nvdriver is pre-1.0 kernel code. A fault can crash the server.** Try it with the array's
important work stopped, and leave *Start at boot* off until you trust it.

## How it works

- Unraid has no compiler, so GitHub Actions in this repository builds nvdriver for the newest six
  Unraid kernels, using the toolchain Unraid's own modules are built with. It runs once a day and
  builds whatever is missing: a new nvdriver release, or a new Unraid kernel.
- The server checks once a day, downloads the build for its kernel and verifies its SHA-256.
  A new build is used from the next start of nvdriver. It is never swapped under running containers.
- The **Nvidia Driver** plugin stays installed. It supplies `nvidia-smi`, CUDA and the container
  runtime, and is the driver you go back to. Select a 580, 615, 620 or 621 series version in it.
- NVIDIA's firmware is not redistributed here. *Download and prepare* extracts it on your server
  from NVIDIA's 580.178.04 installer (about 400 MB). That needs Python, or the Docker service
  running so it can use a throwaway `python:3-alpine` container.
  Some nvdriver releases extract more than earlier ones (0.5.0 does, for Maxwell and the Tesla P100).
  The settings page then asks you to press *Download and prepare* again. The old files keep working.

## GPU support

`nvidia-smi` working does not mean CUDA works. As of 0.5.0, nvdriver does not run CUDA on Maxwell 2
(GTX 900) and Pascal (GTX 10, Quadro P, Tesla P) cards, so **GPU transcoding does not work on them**
in Plex, FileFlows, Jellyfin and the like, which fail or fall back to the CPU. The settings page warns
about these cards before you switch. After a switch it shows what the driver itself reported. Other cards
are listed in nvdriver's [support matrix](https://github.com/nvdriver/nvdriver/blob/master/docs/GPU_SUPPORT_MATRIX.md).

## Builds

**Build nvdriver** runs daily and can be started by hand under *Actions*. **Plugin** tests and
publishes the plugin on every push to `main`. The repository must stay public, because servers
download the builds without signing in.

GitHub turns off scheduled workflows in public repositories after 60 days without repository
activity. It emails you first; re-enable *Build nvdriver* there or updates stop arriving.

## Install

1. Install the *Nvidia Driver* plugin and check that `nvidia-smi` works.
2. In *Plugins → Install Plugin*, paste
   `https://github.com/KaHooli/unraid-nvdriver/releases/download/plugin/unraid-nvdriver.plg`
3. Open *Settings → nvdriver* and press **Download and prepare**. Nothing is switched yet.
4. Stop containers that use the GPU, then press **Switch to nvdriver**.
5. Test your containers. Only then consider *Start nvdriver at boot*.

## When something goes wrong

| Situation | What happens |
|---|---|
| nvdriver does not load, or `nvidia-smi` fails | It is unloaded and the stock driver is loaded again |
| The GPU is in use | The switch is refused and the processes are listed |
| The server goes down within 5 minutes of booting with nvdriver | The next boot uses the stock driver, turns *Start at boot* off and notifies you |
| An Unraid update brings a kernel without a build | The stock driver is used and you are notified |
| You cannot reach the webGUI | Boot Unraid in **Safe Mode** (no plugins), delete `/boot/config/plugins/unraid-nvdriver.plg` and `/boot/config/modprobe.d/unraid-nvdriver.conf`, and reboot. With a USB flash drive you can also delete them on another computer |

A hard kernel hang still needs a manual reset. No plugin can prevent that.

## Development

`tests/run.sh` runs the control script against a simulated Unraid system. `ci/build-driver.sh`
builds one driver package and `ci/build-plugin.sh` builds the plugin.
