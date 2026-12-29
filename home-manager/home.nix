{
  pkgs,
  config,
  ...
}: {
  wayland.windowManager.hyprland = {
    enable = true;
    systemd.enable = false;
    configType = "lua";
    extraConfig = builtins.readFile ./hypr.lua;
  };
  home = {
    username = "peenar";
    homeDirectory = "/home/peenar";
    packages = with pkgs; [
      nurl
      xclip
      tree
      ripgrep
    ];
    file.".ssh/allowed_signers".text = ''
      spencer.liu.liu@gmail.com ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQClqoKJjdGG+JcOwuqxhQ+yt17Agyg2JgLT3FZTRVJpr6eB3TFk49/eXVmRMvuOvbwZHJyNwW5+dnOO2M8+ZitGo6DfGJKy0dZ8L12F3hRiB82yjQg1hvyLTxQ0MaKLuXfe+/yb/5pxVof1Z9AWw+hl8lQO1RD5QQK70yUCoLMAV81FA4gsIcC4eWT+/NBV7ovfPEQ0oMY5zle8c64YcQH5tmlQThXzqIBSL9LCsEJHB6SYv9OVt1QHyu9Zf1P/Eq3/ARt8/p09T+bmaSBGcS3IXdktkOzz0rpHlSOnaf5JSRBh9IqfKNhqT+prhmBm9zooQgk9EwRrKll4nQlg63Q9fz4abjc5+7untJHasPMaBUhe1n9RCIdG7Gg+IITY13SZ8jQiJNeY3JVXuXLTtiv110Ptt3AMkszH+Z7ZsAexdk12Qc18mgb7mRz1xh+RzgvLqX1qTiR0mldZaepA815a3dQVtTUD2Mrx46KvA+WkT1QXlCzAyQ+8za/kVNP7qQcNseuUg1MQhF8+ULE+PpVfgnoKRJjZoeAP2e5NaZPOxRjtSY8AEmzg66iOpgw9yrf6nPSX9LBptKHcpTFPsmQP8VJpr3Y1deWycxoAG47AjEuOpeZx5ZoqZZ8i0RD2iiluwYehPBkqn2i6P9gzT+62uoD3c6VsGHa5DqhSuW1oVQ==
    '';
    sessionPath = ["~/.cargo/bin"];
  };

  services = {
    wlsunset = {
      enable = true;
      latitude = 37.5;
      longitude = -121.9;
      temperature = {
        night = 3000;
      };
      systemdTarget = "hyprland-session.target";
    };

    hypridle = {
      enable = true;
      settings = {
        general = {
          before_sleep_cmd = "loginctl lock-session";
          after_sleep_cmd = "hyprctl dispatch dpms on";
          ignore_dbus_inhibit = false;
          lock_cmd = "pidof hyprlock || hyprlock";
        };

        # Desktop/inference box: no backlight dimming and no auto-suspend
        # (suspend would kill running model servers).
        listener = [
          {
            timeout = 300;
            on-timeout = "loginctl lock-session";
          }
          {
            timeout = 330;
            on-timeout = "hyprctl dispatch dpms off";
            on-resume = "hyprctl dispatch dpms on";
          }
        ];
      };
    };

    blueman-applet = {
      enable = true;
    };
  };

  programs = {
    home-manager.enable = true;
    hyprlock = {
      enable = true;
      settings = {
        general = {
          disable_loading_bar = true;
          ignore_empty_input = true;
          hide_cursor = true;
          no_fade_in = false;
        };

        background = [
          {
            path = "screenshot";
            blur_passes = 3;
            blur_size = 8;
          }
        ];

        input-field = [
          {
            size = "200, 50";
            position = "0, -80";
            monitor = "";
            dots_center = true;
            fade_on_empty = false;
            font_color = "rgb(202, 211, 245)";
            inner_color = "rgb(91, 96, 120)";
            outer_color = "rgb(24, 25, 38)";
            outline_thickness = 5;
            placeholder_text = "\'Password...\'";
            shadow_passes = 2;
          }
        ];
      };
    };

    fuzzel = {
      enable = true;
      settings = {
        main = {
          layer = "overlay";
          terminal = "${pkgs.kitty}/bin/kitty";
        };
        colors.background = "2c2c2c";
      };
    };

    firefox = {
      enable = true;
      configPath = "${config.xdg.configHome}/mozilla/firefox";
    };

    kitty = {
      enable = true;
      themeFile = "Argonaut";
      #extraConfig = (builtins.readFile ./kitty.conf);
    };

    git = {
      enable = true;
      lfs.enable = true;

      settings = {
        user = {
          name = "Spencer Liu";
          email = "spencer.liu.liu@gmail.com";
          signingkey = "/home/peenar/.ssh/gh_sign.pub";
        };
        gpg = {
          format = "ssh";
          ssh.allowedSignersFile = "~/.ssh/allowed_signers";
        };
        commit.gpgsign = true;
        core.sshCommand = "ssh -i /home/peenar/.ssh/id_rsa -o IdentitiesOnly=yes";
      };
    };

    fzf.enable = true;
    starship.enable = true;

    direnv = {
      enable = true;
      nix-direnv.enable = true;
      enableZshIntegration = true;
    };

    zsh = {
      enable = true;
      shellAliases = {
        g = "git";
        gs = "git status";
        gc = "git commit -S";
        gd = "git diff";
        gb = "git branch";
        gl = "git pull";
        gu = "git push";
        ga = "git add";
        gst = "git stage";
        gcl = "git clone";
        gw = "git worktree";
        nv = "nvim";
        gco = "git checkout";
        la = "ls -lhA";
        flakeup = "nix flake lock --update-input";
        fixstore = "nix-store --repair --verify --check-contents";
        nxrb = "nixos-rebuild switch --flake /home/peenar/lt-nix#strix --sudo";
        treetrim = "cd /home/peenar/lt-nix/";
        workup = "cd ~/workspace/";
        tailup = "sudo tailscale up --accept-routes";
        piaUp = "sudo sh -c 'PIA_USER=$(cat ${config.sops.secrets.pia_user.path}) PIA_PASS=$(cat ${config.sops.secrets.pia_pass.path}) ~peenar/manual-connections/run_setup.sh'";
      };
      enableCompletion = true;
      autosuggestion.enable = true;
      oh-my-zsh = {
        enable = true;
        plugins = ["jj" "rust" "git" "git-lfs" "fzf"];
      };
    };
    jujutsu = {
      enable = true;
      settings = {
        user = {
          email = "spencer.liu.liu@gmail.com";
          name = "Spencer Liu";
        };
        signing = {
          behavior = "own";
          backend = "ssh";
          key = "/home/peenar/.ssh/gh_sign.pub";
          backends.ssh.allowed-signers = "/home/peenar/.ssh/allowed_signers";
        };
      };
    };

    neovim = {
      enable = true;
      withRuby = false;
      withPython3 = false;
      sideloadInitLua = true;
    };
  };

  # Nicely reload system units when changing configs
  systemd.user.startServices = "sd-switch";

  services.mako = {
    enable = true;
    settings = {
      default-timeout = 5000;
    };
  };

  # https://nixos.wiki/wiki/FAQ/When_do_I_update_stateVersion
  home.stateVersion = "26.11";
}
