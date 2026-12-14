# Doom on the AZ-America S926

Build a native MIPS DoomGeneric ELF and a full 8 MiB image for the
receiver's W25Q64FV SPI flash. The flash image adds a **Doom** menu
entry. The engine and your own WAD live on the USB drive.

- [Doom ELF and SPI build instructions](work/doomgeneric/README.md)
- [Framebuffer, USB, input, and display timing research](S926_custom_code_report.md)
- [Network loader notes](context_network.md)
- [Separate Linux port plan](S926_linux_port_plan.md)

Keep firmware dumps, build outputs, and game data locally. The build
requires a stock v2.35 update, a full SPI backup from your receiver,
and the firmware compression helper.
