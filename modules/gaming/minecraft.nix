{
  inputs,
  self,
  config,
  ...
}: let
  javaPort = 25565;
  bedrockPort = 19132;
  serverName = "mc";
  unit = "minecraft-server-${serverName}";
  ingress = self.lib.legionNodes.${config.legion.services.game-ingress.node};
in {
  flake.lib = {
    minecraftJavaPort = javaPort;
    minecraftBedrockPort = bedrockPort;
  };

  nixos.modules.gaming = {
    config,
    lib,
    pkgs,
    ...
  }: let
    stateDir = "${config.services.minecraft-servers.dataDir}/${serverName}";
  in {
    imports = [inputs.nix-minecraft.nixosModules.minecraft-servers];
    nixpkgs.overlays = [inputs.nix-minecraft.overlay];

    persistence.directories = [
      {
        directory = stateDir;
        user = config.services.minecraft-servers.user;
        group = config.services.minecraft-servers.group;
        mode = "0770";
      }
    ];
    backups.persist = {
      paths = [stateDir];
      stopUnits = ["${unit}.service"];
    };
    monitoredUnits = ["${unit}.service"];

    services.minecraft-servers = {
      enable = true;
      eula = true;
      servers.${serverName} = {
        enable = true;
        # nix-minecraft's Fabric launcher defaults to nixpkgs' Java 21; 26.x needs 25. The full JDK is already in the closure, the headless one would be a second copy.
        package = pkgs.fabricServers.fabric-26_3.override {jre_headless = pkgs.jdk25;};
        # Bedrock 26.60 drops RakNet, which is still Geyser's default transport.
        # ICE must announce the game ingress's forwarded UDP endpoint, not artemis's home address.
        # ZGC (generational on JDK 25) keeps GC pauses out of the tick loop, and returns heap above the soft limit once nobody plays.
        jvmOpts = "-Xms256M -Xmx4096M -XX:+UseZGC -XX:SoftMaxHeapSize=1536M -XX:ZUncommitDelay=30 -DgeyserTransport=nethernet -DgeyserAdvertiseAddresses=${ingress.publicIPv4},${ingress.publicIPv6}";

        serverProperties = {
          server-port = javaPort;
          motd = "Gooncraft";
          level-name = "world-amplified";
          level-seed = "-1624022916379694412";
          # Read only when the world is created. Terralith replaces Minecraft's own amplified terrain.
          level-type = "minecraft:amplified";
          # Bedrock players cannot sign chat.
          enforce-secure-profile = false;
          white-list = true;
          enforce-whitelist = true;
        };

        # Bedrock players are named with Floodgate's "." prefix; their UUID is
        # 00000000-0000-0000-XXXX-XXXXXXXXXXXX, the XUID in hex.
        whitelist = {
          jeiang_ = "9df0b3a2-034d-4b97-865e-6e8226251784";
          Wiierd = "2001e481-ca78-47e9-a7dd-bca90bf5fa85";
          jkmn = "3e63deaa-3d4e-4104-a3f6-869cd04894fe";
          Enadiz76 = "04d5bea4-1920-4f00-a3b9-5cd58181043b";
          justinmybubble = "e90cc15c-5885-4670-96c6-be196e9e73c7";
          ".FrostFire2601" = "00000000-0000-0000-0009-01f15eafad18";
          ".Enadiz7" = "00000000-0000-0000-0009-01fb6ae2c9e6";
          ".Ix_Saint_vI" = "00000000-0000-0000-0009-01f6b69583e2";
          ".Shanannyyyy" = "00000000-0000-0000-0009-01fb58c7cc39";
          Rebecurrr = "e8bfcd6e-2544-4c3e-a8f7-774910636312";
          Irana = "032acdbb-acd6-4e74-ae3d-01f32405e08b";
          Chae_anator101 = "9993c72e-5afc-477a-9a79-28b912df2d3f";
        };

        files."config/EssentialCommands.properties".value = {
          home_limit = 5;
        };

        # Broadcasts the server as a joinable Xbox Live session, so consoles can join from the Friends tab.
        symlinks."config/Geyser-Fabric/extensions/MCXboxBroadcastExtension.jar" = pkgs.fetchurl {
          url = "https://github.com/MCXboxBroadcast/Broadcaster/releases/download/167/MCXboxBroadcastExtension.jar";
          sha256 = "cc094853495484e00e5d4f8836dfc079193d85692c4ca5ed11c177ec6418ea5b";
        };
        files."config/Geyser-Fabric/extensions/mcxboxbroadcast/config.yml".value = {
          friend-sync.expiry.enabled = false;
        };

        symlinks.mods = pkgs.linkFarmFromDrvs "mods" (builtins.attrValues {
          Fabric-API = pkgs.fetchurl {
            url = "https://cdn.modrinth.com/data/P7dR8mSH/versions/uim1dISX/fabric-api-0.170.0%2B26.3.jar";
            sha512 = "a6788f663f7ab3744611952a1515d61373beb09d8db2f2646003c0260773da8300f6081eb8b67d485a2a7472b42093b85fb8fade63c4cd0284e24c755c49e854";
          };
          Ferrite-Core = pkgs.fetchurl {
            url = "https://cdn.modrinth.com/data/uXXizFIs/versions/d5ddUdiB/ferritecore-9.0.0-fabric.jar";
            sha512 = "d81fa97e11784c19d42f89c2f433831d007603dd7193cee45fa177e4a6a9c52b384b198586e04a0f7f63cd996fed713322578bde9a8db57e1188854ae5cbe584";
          };
          Lithium = pkgs.fetchurl {
            url = "https://cdn.modrinth.com/data/gvQqBUqZ/versions/W9og9eYF/lithium-fabric-0.26.6%2Bmc26.3.jar";
            sha512 = "4c607a6088867b424d3b1ada329dc073090c617f85ca4eb8311bf415e57a499d4c0b02d6fbe3a54cadbe57b36cca6e16871371982dc4316bf37075fa95558403";
          };
          Dungeons-And-Taverns = pkgs.fetchurl {
            url = "https://cdn.modrinth.com/data/tpehi7ww/versions/SeFWyzVX/dungeons-and-taverns-6.2.0.jar";
            sha512 = "50026030aad407fac8cb461d3bc334fd53fc938ead4d80d618fa71c8d020c91c66e77649dea2331e977831d0363e6a39cdb734b8d91060364528baf1ecfc9a0a";
          };
          # A world generated with Terralith cannot run without it.
          Terralith = pkgs.fetchurl {
            url = "https://cdn.modrinth.com/data/8oi3bsk5/versions/aGE3hYAA/Terralith_26.3_v2.6.5%2B26.3.jar";
            sha512 = "918b232df7a855bae89c7fa85affb5ce134e236c4726fa14a5bdaa179eb1e010f040a9fa981f006a0e26e421a2a961bc29a75e99a4500fd18361a8ba81478071";
          };
          # Terralith needs it.
          Lithostitched = pkgs.fetchurl {
            url = "https://cdn.modrinth.com/data/XaDC71GB/versions/bP80o08Y/lithostitched-2.0.8-fabric-26.3.jar";
            sha512 = "2d0f5e68dd7534353fcd94e0b22237d05d7a175a19484fc5f836709ac7144c9e6d3748c0d4d425d59d3cee96f52d1abfa31d9b9974543523f7695f70957ff612";
          };
          Essential-Commands = pkgs.fetchurl {
            url = "https://cdn.modrinth.com/data/6VdDUivB/versions/KANmt7ie/essential_commands-0.42.0-mc26.3.jar";
            sha512 = "6edda40084a85446817e1c393f8ea0a386300762c553990ee2bf613a93623f883be752824635f3d7f1d2a89c7b247cc246afd18a1e0d293ff022433b301e180e";
          };
          # Floodgate authentication and the shared Bedrock port are Geyser defaults.
          Geyser = pkgs.fetchurl {
            url = "https://cdn.modrinth.com/data/wKkoqHrH/versions/lynfGtak/Geyser-Fabric-2.12.2-b1350.jar";
            sha512 = "32a69aec6cdc99e45bcd2c40863a103878f6f06a5e5b3633325afe0ae0dd5cc84207952b6ae901db345d0c59db4eb788969d029095d47152f5427043acae1773";
          };
          Floodgate = pkgs.fetchurl {
            url = "https://cdn.modrinth.com/data/bWrNNfkb/versions/m9eO07Zi/Floodgate-Fabric-2.2.7-b69.jar";
            sha512 = "9185fc96c0f301ee0867d83065c210277062ad3d1536e9d4231263fa32ed3223d008268c48de9e00f0e9a2240a2c45c438934d01efa40b1b523b0d072eb322d5";
          };
        });
      };
    };

    systemd.services.${unit} = {
      # Geyser's bundled libdatachannel dlopens OpenSSL by library name.
      environment.LD_LIBRARY_PATH = lib.makeLibraryPath [pkgs.openssl];
      # libjuice's getifaddrs needs Netlink to gather NetherNet ICE candidates.
      serviceConfig.RestrictAddressFamilies = ["AF_NETLINK"];
    };
  };
}
