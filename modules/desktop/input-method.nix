{ inputs, ... }:

let
  wowtypeFor = pkgs: inputs.wowtype.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
  # 可以单独构建 WowType，验证它与当前 fcitx5 的兼容性。
  perSystem =
    { lib, pkgs, ... }:
    {
      packages = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux { wowtype = wowtypeFor pkgs; };
    };

  aspects.darwin.desktop = {
    homebrew.casks = [ "doubaoime" ];
    system.defaults.CustomUserPreferences =
      let
        doubao = {
          "Bundle ID" = "com.bytedance.inputmethod.doubaoime";
          InputSourceKind = "Keyboard Input Method";
        };
        pinyin = doubao // {
          InputSourceKind = "Input Mode";
          "Input Mode" = "com.bytedance.inputmethod.doubaoime.pinyin";
        };
        nonKeyboard = id: {
          "Bundle ID" = id;
          InputSourceKind = "Non Keyboard Input Method";
        };
        pressAndHold = nonKeyboard "com.apple.PressAndHold";
      in
      {
        # 1 = CapsLock 切到 ABC，与 NixOS 上 CapsLock 单击切换中英一致。
        NSGlobalDomain.TISRomanSwitchState = 1;
        # 两个启用列表都由 Nix 整体接管。第三方输入法只能写在 inputsources：
        # 只写 HIToolbox 不会启用，两边都写会重复出现。
        "com.apple.inputsources".AppleEnabledThirdPartyInputSources = [
          doubao
          pinyin
        ];
        "com.apple.HIToolbox" = {
          # 保留同表里的非键盘服务。
          AppleEnabledInputSources = [
            {
              InputSourceKind = "Keyboard Layout";
              "KeyboardLayout ID" = 252;
              "KeyboardLayout Name" = "ABC";
            }
            (nonKeyboard "com.apple.CharacterPaletteIM")
            (nonKeyboard "com.apple.inputmethod.ironwood")
            pressAndHold
          ];
          AppleSelectedInputSources = [
            pressAndHold
            pinyin
          ];
        };
      };
  };

  aspects.nixos.desktop =
    {
      lib,
      pkgs,
      username,
      ...
    }:
    {
      i18n.inputMethod = {
        enable = true;
        type = "fcitx5";
        fcitx5.addons = [ (wowtypeFor pkgs) ];
      };

      # CapsLock 单击触发 fcitx5，按住为 Ctrl，Shift+CapsLock 保留大写锁定。
      # 使用 Hangul，避免 F13 被 evdev 映射为 XF86Tools。
      services.keyd = {
        enable = true;
        keyboards.default = {
          ids = [ "*" ];
          settings = {
            main.capslock = "overload(control, hangeul)";
            shift.capslock = "capslock";
          };
        };
      };

      home-manager.users.${username} = {
        xdg.configFile."fcitx5/profile".text = lib.generators.toINI { } {
          GroupOrder."0" = "Default";
          "Groups/0" = {
            Name = "Default";
            "Default Layout" = "us";
            DefaultIM = "wowtype";
          };
          "Groups/0/Items/0".Name = "keyboard-us";
          "Groups/0/Items/1".Name = "wowtype";
        };

        # Hangul 由 CapsLock 映射触发；显式移除默认 Ctrl+Space。
        xdg.configFile."fcitx5/config".text = lib.generators.toINI { } {
          "Hotkey/TriggerKeys"."0" = "Hangul";
          # 禁用默认 Shift_L 临时切换，避免单击 Shift 误切中英
          "Hotkey/AltTriggerKeys"."0" = "";
        };

        # 设置界面用 os.replace 原子写，会把软链换成普通文件；下次 switch 按冲突直接替换收回，长期设置只写这里。
        # 开关只认 True/False 字符串，Nix 布尔值会被当成写错而回落默认。
        xdg.configFile."fcitx5/conf/wowtype.conf".text = lib.generators.toKeyValue { } {
          Shuangpin = "True";
          ShuangpinScheme = "Xiaohe";
          # 中英只由 CapsLock 切换，与上面禁用 Shift 临时切换一致。
          ShiftToggle = "Off";
          # 版本由 flake input 管理。
          CheckUpdate = "False";
          # 万象词库只写路径，词库包由每台机器在设置界面里下载一次；文件不在时插件退回自带的雾凇。
          # 不用 Nix 取词库包：它的哈希不随 just up wowtype 更新。
          Lexicon = "~/.local/share/wowtype/dicts/wanxiang/lexicon.tsv";
        };
      };
    };
}
