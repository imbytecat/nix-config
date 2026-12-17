{
  aspects.darwin.desktop = {
    homebrew.casks = [
      "brave-browser"
      "dbeaver-community"
      "obs"
      "qq"
      "spotify"
      "telegram-desktop"
      "tencent-meeting"
      "termius"
      "ungoogled-chromium"
      "visual-studio-code"
      "wechat"
      "winbox"
      "cyberduck"
      "goooler/repo/fl-clash"
      "imbytecat/tap/roxy-browser"
      "imbytecat/tap/ugreen-nas"
      "keka"
      "microsoft-excel"
      "microsoft-powerpoint"
      "microsoft-word"
      "moonlight"
      "mos"
      "movist-pro"
      "openmtp"
      "orbstack"
      "raycast"
      "uuremote"
      "videofusion"
      "wechatwork"
      "windows-app"
    ];

    homebrew.masApps = {
      "iPreview" = 1519213509;
      "Xnip" = 1221250572;
    };
  };

  # Homebrew 的 cask 不把 code 链进 PATH，排在工具链路径之后。
  aspects.homeManager.desktop =
    { lib, pkgs, ... }:
    {
      home.sessionPath = lib.mkAfter (
        lib.optional pkgs.stdenv.hostPlatform.isDarwin "/Applications/Visual Studio Code.app/Contents/Resources/app/bin"
      );
    };
}
