# Minimal Linux on the AZ-America S926

The goal is to replace the factory application with a minimal Linux system that boots directly into Doom, displays it over HDMI, and accepts a USB keyboard. Keep the factory bootloader during bring-up so it can continue to initialize DDR and load code from flash. Keep the known working Doom firmware and the original W25Q64FV dump for recovery.

## Starting point

- The firmware identifies the SoC as a Novatek NT78320. The working Doom build and firmware disassembly provide a MIPS little-endian starting point. No ready-to-use upstream Linux board port has been identified.
- UART output works and can show boot progress. Interactive UART input remains unconfirmed.
- The existing Doom port writes to a 720×576 surface under the factory OS and explicitly commits frames through the firmware's OSD routine. Linux will need to preserve or recreate the hardware state that makes those frames visible.
- USB mass storage works under the factory OS. Its image contains EHCI and generic HID code, but previous probes did not confirm that the physical port delivered keyboard reports.
- The W25Q64FV holds 8 MiB. The boot line `DRAMSize 1024` does not establish the usable Linux RAM map.

## Milestones

1. **Boot Linux in RAM.** Map the bootloader handoff, kernel load area, usable RAM, and regions to reserve. Use a small MIPS kernel with a built-in initramfs and a UART console. Start with boot markers, then bring up the timer and interrupts and reach a minimal userspace shell. Keep the working factory flash image available while developing the RAM boot path.
2. **Display pixels over HDMI.** Try inheriting the configured display using the physical scanout address, stride, pixel format, and a reserved framebuffer region. Draw a changing test pattern to verify that updates appear without a remote press. If the inherited surface requires a commit, reverse engineer the OSD commit sequence before attempting full HDMI initialization. [Linux framebuffer documentation](https://docs.kernel.org/fb/framebuffer.html)
3. **Bring up USB host and HID.** Identify the controller register range, IRQ, clocks, reset, PHY, and handling of low- and full-speed devices. Evaluate Linux's generic EHCI platform driver once those details are known. Confirm flash drive enumeration and storage reads, then check keyboard press and release events through Linux input. Test hub support if the drive and keyboard need to share a port. [Linux EHCI platform driver](https://github.com/torvalds/linux/blob/master/drivers/usb/host/ehci-platform.c)
4. **Launch Doom from Linux.** Build DoomGeneric for the target and connect it to the Linux framebuffer and input interfaces. Mount the drive and load the existing WAD. Verify continuous animation with no input, keyboard press and release, and a reliable quit path.
5. **Boot directly into Doom.** Once RAM boot is reliable, package a kernel and minimal initramfs that the retained bootloader can load from SPI within its size and layout limits. Let `/init` mount USB and launch Doom. Keep a UART recovery shell and a known working full-chip image. Verify cold boot and recovery before making this the regular image.

## Optional small language-model experiment

Measure usable RAM and CPU throughput after Linux boots. Try a tiny quantized model on USB, start with a short context, and record peak memory and tokens per second. Treat it as a feasibility experiment independent of the Doom milestones.

The first deliverable is a repeatable Linux shell over UART. HDMI, USB, and permanent installation follow once that boot path is stable.
