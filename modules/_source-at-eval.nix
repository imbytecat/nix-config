# 求值时取一个包的源码。得到的 store 路径与构建时下载（fetchFromGitHub）的相同，但求值阶段就能读，不算 IFD：
# 读源码里的文件不必等构建，要用的若只是包自带的几个文件，也不必再为同一个仓库加一个版本另算的 flake input。
src:
builtins.fetchTarball {
  inherit (src) url;
  sha256 = src.outputHash;
}
