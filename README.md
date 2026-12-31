# ROCKNIX H700 with the Mali GPU driver

Build a [ROCKNIX](https://github.com/ROCKNIX/distribution) image for Allwinner H700 handhelds
(Anbernic RG35XX family and relatives) that runs the GPU on ARM's own Mali driver instead of
the open-source Panfrost driver, with Vulkan, and with Panfrost still available as a switch.

One script does everything: it fetches ROCKNIX, applies the patches in `patches/`, builds, and
tells you which file to flash.

```sh
./build.sh
```

> [!WARNING]
> **A full build takes several hours and about 80 GB of disk space.** It compiles ROCKNIX's
> whole toolchain and every package from source, twice (32-bit and 64-bit), and downloads all
> their sources on the way. Make sure the disk you build on has room: by default that's the
> `rocknix/` folder next to this README; `--src /path/on/a/bigger/disk` builds elsewhere.
> Later builds reuse that work and are much faster. The script repeats this warning, shows how
> much space is free, and asks before it starts. `./build.sh --check` only checks that the
> patches apply, in under a minute, without building.

**Status:** working, daily-used on one device (Anbernic RG35XX-2024). Built on one specific
ROCKNIX commit; see [Which ROCKNIX it builds on](#which-rocknix-it-builds-on) before
pointing it at anything newer.

> [!TIP]
> **Just want to install it?** You don't need to build anything. Download a ready image from
> this repository's [Releases page](../../releases/latest), then follow
> [Installing the result](#installing-the-result). Pick DDR3 or DDR4 as explained there, and
> check the download against `SHA256SUMS` if you can. Building is only needed to change the
> patches or move to a newer ROCKNIX.

---

## Contents

- [Why](#why)
- [What you get](#what-you-get)
- [Requirements](#requirements)
- [Building on Windows](#building-on-windows)
- [Usage](#usage)
- [What the script does, step by step](#what-the-script-does-step-by-step)
- [Installing the result](#installing-the-result)
- [Checking that it works](#checking-that-it-works)
- [Switching between Mali and Panfrost](#switching-between-mali-and-panfrost)
- [Which ROCKNIX it builds on](#which-rocknix-it-builds-on)
- [What the patches change](#what-the-patches-change)
- [Why it builds instead of patching a downloaded image](#why-it-builds-instead-of-patching-a-downloaded-image)
- [Known issues](#known-issues)
- [Troubleshooting](#troubleshooting)
- [Moving to a newer ROCKNIX](#moving-to-a-newer-rocknix)
- [Related work](#related-work)
- [Licenses](#licenses)

---

## Why

The H700's GPU is a Mali-G31. Stock ROCKNIX drives it with Panfrost (Mesa), which is good for
OpenGL ES but has only an experimental Vulkan driver for this GPU generation. ARM's own driver
(the "blob") has complete OpenGL ES 3.2 and Vulkan 1.x, and on GPU-heavy games such as
PPSSPP's Vulkan backend it is noticeably faster.

ROCKNIX already ships the Mali driver for Rockchip devices with the same GPU (RK3326). It does
not work on the H700 out of the box, for three independent reasons, all fixed here:

1. **The kernel driver never takes the GPU out of reset**, so probing fails, and later the
   board hard-freezes the first time the GPU's power domain is switched off.
2. **The H700's Mali-G31 was built without AFBC** (ARM's framebuffer compression). The
   Rockchip build of the blob assumes every G31 has it and uses it for render targets and
   window buffers. On the H700 every such write is a GPU fault, and the screen stays black.
3. **The display controller can only show physically contiguous memory**, and the blob
   allocates its window buffers from non-contiguous memory.

Getting it smooth took a few more fixes (frame pacing at 120 Hz, RetroArch's black frame
insertion, 32-bit RetroArch cores). Everything is listed in
[What the patches change](#what-the-patches-change).

## What you get

An ordinary ROCKNIX image for H700 devices, plus:

- **Mali driver by default**: kernel driver `mali_kbase` r54p2 and the Mali-G31 user-space
  blob (`bifrost-g31-g29p1`), for 64-bit and 32-bit programs.
- **Vulkan** through the Mali driver (for example PPSSPP, and any PortMaster port that uses it).
- **Panfrost is still there**: switch back with the GPU driver option in ROCKNIX's system
  settings and a reboot.
- GPU frequency scaling (420 to 648 MHz) working with ROCKNIX's existing GPU overclock and
  performance settings.
- Sleep and wake with the Mali driver loaded (see the note below on what was re-tested).

Verified on the device with this patch set: EmulationStation at 60 and 120 Hz, PPSSPP
(Vulkan), RetroArch 64-bit cores (black frame insertion on and off), a 32-bit RetroArch core
(gpsp, `glcore` video driver), a PortMaster port drawing through SDL's KMSDRM backend,
`vkcube`, and GPU frequency scaling and overclock. Patch 7 was tested separately on a
large 64-bit Vulkan game (see its section). Sleep/wake (three cycles with
EmulationStation running, then a game) was tested with patch 1 only, before patches 3 to 6
were added; it hasn't been re-run since.

## Requirements

- A Linux PC, x86_64. The build was done on an Arch-based distribution; ROCKNIX's build
  scripts also support Debian/Ubuntu and others. On Windows, use WSL2: see
  [Building on Windows](#building-on-windows).
- About **80 GB of free disk space** under the folder you build in, and a few hours for the
  first build (later builds only rebuild what changed).
- `git`, `make`, `python3`. ROCKNIX's build checks for everything else it needs when it starts
  and offers to install missing packages (it will ask for `sudo`).
- Internet access during the build: ROCKNIX downloads all package sources, including the Mali
  blob, while building.
- Alternatively, with `--docker`, docker or podman instead of the host packages. ROCKNIX's
  build container is used; this route has not been tested with these patches yet.

## Building on Windows

ROCKNIX can only be built on Linux, but Windows 10 and 11 can run Linux through **WSL2**, and
the build works there like on any Ubuntu machine. This route hasn't been tested with these
patches yet; if something goes wrong, the notes below are the usual suspects.

1. **Install WSL2 with Ubuntu.** In PowerShell opened as administrator:

   ```powershell
   wsl --install -d Ubuntu
   ```

   Restart if asked, then open **Ubuntu** from the Start menu and create a user when it asks.

2. **Give WSL enough memory** (optional on 16 GB PCs, recommended on 8 GB ones). WSL2 gets half
   of the PC's RAM by default, and parts of the build need a lot of it. Create
   `%UserProfile%\.wslconfig` with:

   ```ini
   [wsl2]
   memory=8GB
   swap=8GB
   ```

   Use about three quarters of your RAM for `memory`. Run `wsl --shutdown` in PowerShell so it
   takes effect, then open Ubuntu again.

3. **Clone and build inside Ubuntu's own filesystem**, in the Ubuntu terminal:

   ```sh
   sudo apt update && sudo apt install -y git make python3 curl
   cd ~
   git clone <this repository>
   cd rocknix-h700-mali
   ./build.sh
   ```

   ROCKNIX's dependency check then installs the rest of what it needs with `apt` (it asks
   for your Ubuntu password).

4. **Get the result.** In Windows Explorer the output folder is at

   ```
   \\wsl$\Ubuntu\home\<your Ubuntu user>\rocknix-h700-mali\rocknix\target\
   ```

   From there, flash the `.img.gz` with balenaEtcher or Raspberry Pi Imager, or copy the
   `.tar` to the device's `update` network share. See
   [Installing the result](#installing-the-result).

Things that go wrong on Windows:

- **Don't build on a Windows drive.** Paths like `/mnt/c/Users/...` are the Windows disk seen
  from Linux: much slower, and the build breaks on its case-insensitive file names, symlinks
  and permissions. Stay under `~` inside Ubuntu. The script refuses to build under `/mnt/<drive>/`.
- **Clone inside Ubuntu, not with Git for Windows.** Git for Windows usually converts files to
  Windows line endings, which breaks shell scripts (`bash\r: No such file or directory`) and
  patches. This repository's `.gitattributes` forces Unix line endings, so a Windows clone
  should be fine, but cloning inside Ubuntu avoids the question entirely. A clone made before
  that file existed can be fixed with `git rm --cached -r . && git reset --hard`.
- **Disk space is taken from drive C:.** Ubuntu's files live in a virtual disk file that grows
  as needed (by default under `%LocalAppData%\Packages\`), so C: needs the ~80 GB free. It
  doesn't shrink by itself when you delete the build; after deleting it, shut WSL down
  (`wsl --shutdown`) and compact the disk, for example with `diskpart`'s `compact vdisk` or,
  on recent WSL versions, `wsl --manage Ubuntu --set-sparse true`.
- **It's slower than native Linux**, so plan for the long end of "several hours" on the first
  build. Keep the PC from sleeping while it runs; WSL pauses when Windows sleeps.
- **Docker Desktop** with its WSL2 backend can run the `--docker` build instead of installing
  packages into Ubuntu. Run `./build.sh --docker` from the Ubuntu terminal, still inside
  Ubuntu's filesystem.

## Usage

```sh
git clone <this repository>
cd rocknix-h700-mali
./build.sh                 # tested ROCKNIX base, build into ./rocknix
```

Options:

| Option | Meaning |
|---|---|
| `--ref tested` | Build on the ROCKNIX commit these patches were tested on. **Default.** |
| `--ref latest` | Build on ROCKNIX's latest published release (the one with downloadable images). See [below](#which-rocknix-it-builds-on). |
| `--ref next` | Build on the tip of ROCKNIX's development branch. Experimental. |
| `--ref <ref>` | Any ROCKNIX tag, branch or commit. |
| `--src DIR` | Where the ROCKNIX checkout lives (default `./rocknix`). Reused on later runs. |
| `--docker` | Build in ROCKNIX's build container instead of on the host. |
| `--release` | Build images to publish: see [Building images to publish](#building-images-to-publish). Implies `--docker`. |
| `--check` | Fetch and apply the patches, but don't build. Quick way to see if a ref works. |
| `--yes` | Don't ask for confirmation before building (for unattended runs). Without a terminal the script never asks. |

Examples:

```sh
./build.sh --check --ref latest      # does the newest release take the patches?
./build.sh --src /mnt/big/rocknix    # build on a bigger disk
```

Running it again is safe: it reuses the checkout, resets its `h700-mali` branch to the chosen
ROCKNIX commit, re-applies the patches and lets ROCKNIX rebuild only what changed.

### Building images to publish

An ordinary build records details of the machine it was built on inside the image: the
kernel's version string names the user and host (`Linux version … (user@host)`), hundreds of
binaries contain the build folder's full path (usually including the home folder, so the
user name), the build date is in the local time zone, and the update `.tar` lists the user as
owner of every file. Fine for yourself, not for images you hand out.

`./build.sh --release` avoids all of that:

- It builds in ROCKNIX's build container with the checkout mounted at `/build`, so every
  compiled-in path is `/build/…`.
- The container gets a bare environment (no `HOME`, `USER` or other host variables, which
  ROCKNIX's docker target would otherwise copy in), UTC as the time zone, and a generic kernel
  build user and host.
- The patch commits in the checkout always get the same hashes for the same ROCKNIX base
  (fixed committer, dates taken from the patches), so the `BUILD_ID` the image reports can be
  reproduced from this repository.
- After the build it unpacks the update `.tar`, searches the kernel and every file of the
  system image for this machine's user name, host name, home folder, build path and local
  time zone, and fails if it finds any. The `.img.gz` files hold the same kernel and system
  image.

It needs docker (or podman) and `unsquashfs` (package `squashfs-tools`). The first release
build is a full build in a fresh checkout, so use a separate `--src` folder for it.

## What the script does, step by step

1. **Resolves the base.** `tested` is a fixed ROCKNIX commit (`0864f4c`, from the `next`
   branch, December 2026). `latest` asks GitHub which release is marked as latest, the one
   whose images are on ROCKNIX's download page (for example `20261202`). Release names are
   dates. A newer date tag can exist before its release is published; `latest` ignores those.
2. **Gets the ROCKNIX source.** The first run clones
   `https://github.com/ROCKNIX/distribution.git` as a partial clone: full history, but file
   contents only for what gets checked out. Later runs fetch into the same checkout. It
   refuses to touch a checkout with uncommitted changes, or a folder that isn't a ROCKNIX
   checkout.
3. **Checks out the base** as a local branch called `h700-mali`. Anything previously on that
   branch is replaced.
4. **Applies the patches** in `patches/` with `git am`, one commit each, so `git log` in the
   checkout shows exactly what was added. If a patch doesn't apply, it stops, undoes the
   partial apply, and names the patch.
5. **Builds** with `make H700` (or `make docker-H700`). This builds the 32-bit (arm) half
   first, which is needed for 32-bit RetroArch cores and the 32-bit Mali libraries, then the
   64-bit image. The full log goes to `build-H700.log` in the checkout.
   On Arch-based hosts ROCKNIX's dependency check asks for `gcc-12`/`g++-12` by name, even
   though nothing in the build calls them. If they're missing, the script points those names
   at the host compiler with links in `<checkout>/.host-gcc12` (only for this build; nothing
   is installed system-wide).
6. **Reports the results**: the images and the update file, each with its SHA-256 and what
   it's for.

## Installing the result

A release on the [Releases page](../../releases/latest), or your own build in
`<checkout>/target/`, has these three files:

| File | Use |
|---|---|
| `ROCKNIX-H700.aarch64-<date>-DDR4.img.gz` | Fresh install on an SD card, boards with LPDDR4 memory |
| `ROCKNIX-H700.aarch64-<date>-DDR3.img.gz` | Fresh install on an SD card, boards with LPDDR3 memory |
| `ROCKNIX-H700.aarch64-<date>.tar` | Update an existing ROCKNIX install, keeping settings and games |

**Which image, DDR3 or DDR4?** The two differ only in the bootloader, which has to match the
memory chip on your board (different production runs of the same device use different
memory). Use the same variant as the official ROCKNIX image that boots on your device. The
`.tar` update doesn't need the choice: it detects the memory type on the running device.

**Fresh install** (erases the card):

- Graphical: write the `.img.gz` with balenaEtcher or Raspberry Pi Imager; both accept the
  compressed file directly.
- Command line (replace `/dev/sdX` with your card, double-check it with `lsblk`):

  ```sh
  gunzip -c ROCKNIX-H700.aarch64-<date>-DDR4.img.gz | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress
  ```

**Update an existing ROCKNIX install** (keeps settings, saves and games):

1. Copy the `.tar` into the device's `/storage/.update/` folder: over the network share named
   `update`, by SSH, or by putting the SD card in your PC. If `scp` fails to the device, pipe
   through SSH instead, using a temporary name so a half-copied file is never installed:

   ```sh
   cat ROCKNIX-H700.aarch64-<date>.tar | ssh root@<device> 'cat > /storage/.update/.incoming; sync'
   ssh root@<device> 'sha256sum /storage/.update/.incoming'   # compare with SHA256SUMS (or the .tar.sha256 file of your own build)
   ssh root@<device> 'mv /storage/.update/.incoming /storage/.update/ROCKNIX-H700.aarch64-<date>.tar && sync && reboot'
   ```

2. Reboot. The update is installed during boot.

**Don't use ROCKNIX's built-in online updater** on a device running this build. It installs
the official release, which has none of these changes; you'd be back to Panfrost only. To
update, install the `.tar` from a newer release here, or rebuild with this script.

## Checking that it works

On the device, over SSH:

```sh
grep "GL renderer" /var/log/sway.log          # GL renderer: Mali-G31 ...
cat /sys/class/devfreq/1800000.gpu/max_freq   # 600000000, or 648000000 with GPU overclock on
cat /sys/class/misc/mali0/device/power_policy # coarse_demand [always_on]
vulkaninfo --summary | grep deviceName        # Mali-G31
gpudriver                                     # libmali
```

If `GL renderer` names something other than Mali-G31, the compositor started before the GPU
driver was ready, or the Panfrost setting is active.

The kernel log should contain `GPU identified as 0x3 arch 7.0.9 r0p0` and `Probed as mali0`,
and no `DATA_INVALID_FAULT` lines during normal use (see [Known issues](#known-issues) for
the one exception).

## Switching between Mali and Panfrost

ROCKNIX's existing GPU driver switch now works on the H700. The setting is the GPU driver
option in the system settings menu (stored as `gpu.driver`, values `libmali` and `panfrost`);
it takes effect after a reboot. Mali is the default on a fresh install.

What the switch does at boot (`/usr/bin/gpudriver`):

- **libmali**: unloads Panfrost, loads `mali_kbase`, and bind-mounts the Mali libraries from
  `/usr/lib/mali` and `/usr/lib32/mali` over Mesa's `libEGL`, `libGLESv2`, `libgbm` and so on.
  Panfrost's Vulkan driver is hidden so only the Mali one is found.
- **panfrost**: unloads `mali_kbase`, loads Panfrost, removes the bind mounts, and hides the
  Mali Vulkan driver. Mesa's experimental Panfrost Vulkan driver (panvk) is enabled in this
  mode, with three fixes for this GPU generation included.

That's why Panfrost had to become a kernel module (in the stock H700 kernel it's built in and
would always claim the GPU first).

## Which ROCKNIX it builds on

The patches were developed, built and tested on ROCKNIX commit
`0864f4c89ac560d2c8a4d073fc80fe470d0b90ab` (the `next` branch as of 4 December 2026, Linux
7.2, sway as the compositor). `./build.sh` with no options builds on exactly that commit, and
the result is byte-for-byte the source tree that was tested.

That commit is ROCKNIX release **`20261202`** (the current published release as of
9 December 2026) plus 14 later commits, none of which touch the H700: fixes for other devices
and emulator version bumps. So the default build is, in practice, the current official
release with the Mali changes added.

`--ref latest` builds on the published release itself. All seven patches apply to `20261202`
as they are. Each time ROCKNIX publishes a new release, `latest` moves to it, and whether the
patches still apply (and still work) depends on what that release changed.

**Coming next upstream: KWin and Linux 7.3.** ROCKNIX's `next` branch and the unreleased
`20261208` tag already change the H700 in two big ways, and the patches don't apply to them:

- **The compositor changed from sway to KWin.** The Mali blob has only been tested under
  sway. It may well work under KWin, but nobody has checked.
- **The kernel moved from Linux 7.2 to 7.3.5.** The Mali kernel driver and the reset/power
  patches have only been tested on 7.2.

The textual conflicts are small (three patches touch lines ROCKNIX also changed; see
[Moving to a newer ROCKNIX](#moving-to-a-newer-rocknix)), but porting them should come with a
round of testing on a device. Once a release with these changes is published, `--ref latest`
will stop at the first conflicting patch until the patches are ported; `--ref tested` keeps
working regardless.

## What the patches change

Seven patches, one commit each in the built tree. In order:

### 1. `H700: use the Mali blob GPU stack`

The core of the work.

**Device options** (`projects/ROCKNIX/devices/H700/options`):
`MALI_FAMILY="bifrost-g31"`, `GRAPHIC_DRIVERS="mali panfrost"` (both drivers, switchable),
`VULKAN_SUPPORT="yes"`, `VULKAN="vulkan-loader"`, `ADDITIONAL_DRIVERS="mali-bifrost"` (the
kernel driver), `ADDITIONAL_PACKAGES="libmali"` (the blob).

**Kernel config**: `CONFIG_DRM_PANFROST=m` instead of `=y`, so the driver switch can keep
Panfrost off the GPU.

**Kernel driver** (`mali-bifrost` package, ROCKNIX's `mali_kbase` r54p2): built for the H700
with the devicetree platform and GPU frequency scaling (`CONFIG_MALI_DEVFREQ=y`). Patches in
`devices/H700/patches/mali-bifrost/`:

- `0001`, `002`, `004`: the same patches ROCKNIX uses for RK3326 (reset control and runtime
  power management in the devicetree platform, interrupt name lookup, a devfreq resume fix).
- `005-platform-devicetree-hold-gpu-in-reset-across-runtime-pm.patch` (new): the H700 fix.
  The GPU's reset line is released when the driver starts (otherwise the GPU ID register
  reads 0 and probing fails), and the GPU is put back in reset whenever it's runtime
  suspended, before its power domain is switched off. Without that, the first time the domain
  went off with the GPU out of reset, the whole board froze. This is the same sequence the
  Panfrost driver uses on this SoC. The GPU's regulator stays on (it's an always-on supply on
  these boards), which also keeps its enable count balanced on driver unload.
- RK3326's `003-fix-unbalanced-regulator.patch` is deliberately not used: 005 replaces it.

**Mali blob** (`libmali` package): the H700 uses the same blob source as RK3326
(JeffyCN's libmali mirror, `bifrost-g31-g29p1`, Wayland/GBM), installed and arranged the same
way. Then `scripts/patch-libmali-noafbc.py` patches the blob to never use AFBC. It changes
three instructions in `libmali.so.1.10.0`:

- the per-format "AFBC supported" check returns false, which covers every Vulkan image;
- the OpenGL ES surface/renderbuffer layout builder's "use AFBC" argument is forced off (the
  blob already takes that path for surfaces smaller than 16x16, so this is a well-trodden
  path, just used for every size);
- the default of the blob's `WAYLAND_AFBC` setting becomes false, so Wayland window buffers
  are plain linear buffers.

The script refuses to patch anything except the exact library file it knows (checked by
SHA-256, and each instruction is compared before it's changed), so a future blob update
stops the build with a clear message instead of producing a broken driver.

**Contiguous scanout memory**: `90-mali-dma-heap.rules` makes the dma-heap name the blob
allocates window buffers from (`system-uncached`) point at the CMA heap
(`default_cma_region`), which the display controller can scan out. The blob needs no
environment variable or wrapper for this.

**GPU overclock at boot**: `90-gpu-devfreq.rules` re-runs ROCKNIX's
`400-set_gpu_overclock` quirk when the GPU's frequency scaling appears. The Mali driver
finishes probing a second or two after that quirk first runs at boot, so without the rule the
GPU frequency limit could be left wrong.

**Panfrost mode extras**: three Mesa patches for the experimental panvk Vulkan driver on 4-wide
Bifrost GPUs like the G31 (subgroup operations, indexed indirect draws with no indices, and
spreading the index min/max search over the GPU), and `PAN_I_WANT_A_BROKEN_VULKAN_DRIVER=1` in
the UI environment, which panvk requires before it exposes itself on a GPU it doesn't
officially support.

### 2. `libmali: H700: keep Wayland windows mapped on surface destroy`

When a program destroys its EGL window surface, the blob attaches an empty buffer to the
Wayland surface and commits it, which unmaps the window. Mesa doesn't do this. Programs that
keep their window and create a new EGL surface for it, as RetroArch does when it restarts its
video driver (for example when black frame insertion is toggled), then got their window
destroyed by the compositor and crashed. Two more instructions in the patch script remove the
attach and commit.

### 3. `H700: use the always_on Mali power policy`

The Mali kernel driver's default power policy, `coarse_demand`, powers the GPU down between
frames. At 120 Hz that costs enough time that frames miss their vblank. `90-mali-power-policy.rules`
sets `always_on` when the driver binds. The GPU then stays powered while the Mali driver is
loaded; no battery cost could be measured with EmulationStation idling. To compare, `echo coarse_demand > /sys/class/misc/mali0/device/power_policy` as
root switches back until the next boot.

### 4. `quirks: H700: default the CPU governor to schedutil`

With the `ondemand` CPU governor, scrolling EmulationStation at 120 Hz looked uneven on the
Mali driver, even though every frame reached the screen on time by all measurements. The
`schedutil` governor raises the clock faster for bursts of work and fixes it. ROCKNIX's H700
governor quirk now picks `schedutil` as the default, but only if you haven't chosen a CPU
governor yourself.

### 5. `retroarch: keep Wayland present pacing without fresh feedback`

RetroArch's Wayland frame pacing waits for the compositor's "frame was presented" feedback.
If the previous frame's feedback hadn't arrived yet, it skipped waiting altogether. The Mali
blob presents from its own thread, so feedback often arrives a little late, and with black
frame insertion that showed up as heavy flicker (27 to 49 mistimed frames a second). The
patch keeps pacing to the display's refresh grid when feedback is late: down to 0.1 to 0.3 a
second. Harmless on other drivers and devices.

### 6. `libmali: H700: ship and patch the 32-bit blob`

32-bit RetroArch (`retroarch32`, used for the desmume, gpsp, pcsx_rearmed32 and yabadabadoo
cores) had no 32-bit Mali library and fell back to Mesa's software renderer.
`ADDITIONAL_PACKAGES_32BIT="libmali"` adds the 32-bit blob, and the patch script carries
the same five patches for its ARM (Thumb-2) code. The driver switch already handles the
32-bit libraries the same way as the 64-bit ones.

### 7. `libmali: H700: give 64-bit programs a 4 GB JIT address zone`

When a 64-bit program starts using the GPU, the blob asks the kernel driver for a 1 GB
"JIT" address zone (`KBASE_IOCTL_MEM_JIT_INIT`). The blob uses this zone for GPU working
memory it reserves on demand while rendering. `mali_kbase` r54p2 creates exactly 1 GB.
Rockchip's g29p1 kernel driver, which the blob was built against, makes the zone 4 GB for
the same request. Large Vulkan scenes reserve more than 1 GB of that address space, even
though only a few tens of MB of it is ever backed by memory. Once the zone is full, every
further JIT allocation fails: the kernel log fills with `Failed to map memory on GPU`
(hundreds a second) and the program stalls.

The patch script changes the requested size to 4 GB (two instructions:
`mov w5, #0x40000000` / `lsr w5, w5, w1` become their 64-bit forms with `0x100000000`).
The process's GPU address layout then matches g29p1's: 3840 MB SAME_VA, 4096 MB JIT,
256 MB EXEC_VA. 32-bit programs aren't affected: for them the kernel ignores the requested
size and JIT always uses the existing 4 GB zone.

Tested with a large 64-bit game port (Vulkan) in a scene that showed the errors whenever
the camera turned. With the stock blob it logged 177 to 348 errors a second while turning.
With the patched one it logged none, and its JIT zone peaked at 1104 MB. The zone layout can
be checked as root while a program runs: `cat /sys/kernel/debug/mali0/ctx/<pid>_*/mem_zones`.

## Why it builds instead of patching a downloaded image

Downloading the official ROCKNIX image and dropping the driver into it would be much faster,
but it can't be done reliably:

- **The kernel itself has to change.** The official H700 kernel has Panfrost built in, and a
  built-in driver claims the GPU before the Mali driver can. Changing that means building a
  kernel.
- **The Mali kernel driver must be compiled against the exact kernel build** of the image it
  runs on (same version, configuration and compiler). That needs ROCKNIX's toolchain and
  kernel tree at the same commit as the image, which is most of a ROCKNIX build anyway.
- **The official image is missing more than the driver**: the 32-bit Mali libraries, the
  driver switch setup for this device, the GLES-only SDL build the switch uses, and a patched
  RetroArch. Each would have to be built with the same toolchain and fitted into the image's
  read-only system file by hand.

Building the whole image from source with the changes in place gives the same result the
supported way, and the build is reproducible.

## Known issues

- **PortMaster ports that stop EmulationStation themselves can quit right away, leaving a
  black screen.** ROCKNIX (including the tested base) starts every game in a systemd scope that
  is stopped together with EmulationStation's service (`essway.service`). Some port launchers
  stop that service so they can draw directly to the screen, which kills the launcher itself.
  This is ROCKNIX behaviour, not the GPU driver, and it happens with Panfrost too. A launcher
  can move itself out of the game scope first; adding this at the top of the port's `.sh`
  file fixes it:

  ```bash
  if [ "$PORT_DETACHED" != "1" ] && [ "$(id -u)" = "0" ] \
     && grep -q "/games.slice/" /proc/self/cgroup 2>/dev/null; then
    exec systemd-run --scope --quiet --unit="port-launch-$$" \
      -- /usr/bin/env PORT_DETACHED=1 /usr/bin/bash "$0" "$@"
  fi
  ```

  If you get stuck on a black screen, `systemctl start essway` over SSH brings
  EmulationStation back.
- **One GPU fault when a program draws straight to the display** through SDL's KMSDRM
  backend (without the compositor). A single `DATA_INVALID_FAULT` appears in the kernel log
  at startup, then none. The program runs and looks correct. Probably one more AFBC use in
  the blob's GBM path that the patches don't cover yet.
- **The `ondemand` CPU governor makes EmulationStation scrolling look uneven** with the Mali
  driver. The default is now `schedutil` (patch 4); if you pick `ondemand` yourself, expect it.
- The blob uses more memory than Panfrost (reported around 50 MB more in a large game by the
  project under [Related work](#related-work)). On 1 GB devices that can matter for very large
  ports.
- Tested on one device model (RG35XX-2024). Other H700 devices use the same SoC and GPU and
  are expected to behave the same, but haven't been tried.

## Troubleshooting

**`patch '…' does not apply to …`**: ROCKNIX changed a file the patch also changes. Use
`--ref tested`, or port the patch ([next section](#moving-to-a-newer-rocknix)).

**`… has uncommitted changes`**: the checkout in `--src` was edited. Commit or stash the
changes inside it, or delete the folder and let the script clone again.

**The build stops with `unexpected sha256 … refusing to patch`**: ROCKNIX switched to a
different Mali blob. The AFBC patches are instruction-level changes for one exact file, so
they have to be found again in the new blob before it can be used on the H700. The old blob
can't simply be dropped in either, because it has to match the libmali package's other files.

**The build stops in `mali-bifrost`** (applying `devices/H700/patches/mali-bifrost/…` or
compiling): ROCKNIX updated the Mali kernel driver or the kernel. The kernel patches need
porting, and after that, sleep/wake and GPU-heavy games should be re-tested before trusting
the image, since that's where a mistake shows up as a frozen board.

**`gcc-12` missing / dependency check fails**: on Arch-based hosts the script handles
`gcc-12` itself. For other missing packages, follow ROCKNIX's prompt, or use `--docker`.

**Out of disk space**: build somewhere else with `--src /path/on/a/bigger/disk`. ROCKNIX's
downloads and build folders all live inside the checkout.

**After installing, `GL renderer` isn't Mali-G31**: check `gpudriver` prints `libmali`, and
that `dmesg | grep mali` shows `Probed as mali0`. If the driver probed but the compositor
started without it, reboot once and check again.

## Moving to a newer ROCKNIX

When ROCKNIX moves on and a patch stops applying:

```sh
./build.sh --check --ref latest          # see which patch fails
cd rocknix
git am -3 ../patches/*.patch             # stops at the failing patch
# fix the conflicting files, then:
git add -A && git am --continue          # repeat for each patch that stops
git format-patch -o ../patches.new <base>..HEAD
```

Then replace `patches/` with the new set, build, and test on a device: boot to the menu,
a GPU-heavy game, sleep and wake a few times, RetroArch with black frame insertion. Once it's
good, set `TESTED_REF` at the top of `build.sh` to the new base commit.

Known conflicts against ROCKNIX `next` and the unreleased `20261208` tag (9 December 2026):

- `devices/H700/linux/linux.aarch64.conf`: ROCKNIX added kernel options next to
  `CONFIG_DRM_PANFROST`. Just set it to `=m` again.
- `packages/graphics/libmali/package.mk`: ROCKNIX added RK3588 to the same device lists the
  H700 is added to. Add `H700` next to it.
- `devices/H700/options`: the window manager lines changed (`kwin-env`). Keep ROCKNIX's
  version and re-add the `ADDITIONAL_PACKAGES_32BIT` line.

Beyond the conflicts, the move to KWin and Linux 7.3 needs real testing on a device (see
[Which ROCKNIX it builds on](#which-rocknix-it-builds-on)).

## Related work

[Knifethrower/h700-mali-wayland](https://github.com/Knifethrower/h700-mali-wayland) solved the
same problem independently, on an RG34XXSP, with the same kernel driver and the same blob:

- **Kernel**: their two patches do the same as patch `005` here (release the reset at start,
  reset around power-domain off/on, regulator left on). Either works.
- **AFBC**: they keep the blob unmodified and put a small library in front of it that steers
  the blob away from AFBC from the outside. This project patches the blob itself instead,
  which also covers Vulkan and 32-bit programs, and needs no extra library in the loading path.
- **Contiguous memory**: they set the blob's `MALI_WSIALLOC_MEMORY_HEAP_NAME` environment
  variable; here a udev rule renames the heap instead, so no environment is needed.

Programs don't notice the difference: they load the standard `libEGL`, `libGLESv2`, `libgbm`
and `libvulkan` names either way. A patched `libmali.so` from this build should also run on
their kernel driver (the kernel interface is identical), though that combination hasn't been
tried.

## Licenses

- The patches in `patches/` modify ROCKNIX, which is GPL-2.0; they're under the same license.
  The kernel driver patches are GPL-2.0 like the driver.
- `build.sh` is GPL-2.0. The full text is in [`LICENSE`](LICENSE).
- The Mali blob (`libmali`) is proprietary ARM software under ARM's end user license
  agreement. It isn't in this repository's source: a build downloads it from the same place
  ROCKNIX's own build does. The images on the Releases page do contain it (patched as
  described above), just as the official ROCKNIX images for Rockchip devices contain the same
  blob, and include its license under `/usr/share/licenses/libmali/`.
- Released images contain ROCKNIX and everything it ships, each under its own license.
  Their sources are ROCKNIX's
  ([github.com/ROCKNIX/distribution](https://github.com/ROCKNIX/distribution)) plus the
  patches here; `build.sh` reproduces a release from them.
