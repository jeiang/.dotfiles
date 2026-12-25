{lib, ...}: let
  # The board does not POST without a display: an EDID dummy plug sits in this card's HDMI port.
  dgpuPci = "0000:03:00.0";
in {
  flake.lib = {
    artemisDgpuPci = {
      full = dgpuPci;
      # MangoHud's own pci_dev format drops the domain's leading zeros.
      short = lib.removePrefix "000" dgpuPci;
    };
    # For gamemode, which takes only an index: the iGPU's display function is
    # pci-stubbed, so the dGPU is card1, not card0.
    artemisDgpuCardIndex = 1;
  };

  nixos.modules.artemis = {pkgs, ...}: {
    # The Wi-Fi and Bluetooth chip stays off. It has no firmware here, and btusb would retry loading that forever.
    boot.blacklistedKernelModules = ["btusb" "mt7921e"];

    hardware = {
      facter = {
        reportPath = ./facter.json;
        # In the initrd, amdgpu and its firmware would more than double its size.
        detected.boot.graphics.kernelModules = [];
      };

      # linux-firmware is 840 MiB; this is what the GPU, the CPU and the wired network card load.
      enableRedistributableFirmware = false;
      cpu.amd.updateMicrocode = true;
      firmware = [
        (pkgs.runCommand "artemis-firmware" {} ''
          mkdir -p $out/lib/firmware
          cd ${pkgs.linux-firmware}/lib/firmware
          cp -r amdgpu amd-ucode rtl_nic $out/lib/firmware
        '')
      ];
    };
  };
}
