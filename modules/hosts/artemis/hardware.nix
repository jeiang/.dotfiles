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

  nixos.modules.artemis.hardware.facter.reportPath = ./facter.json;
}
