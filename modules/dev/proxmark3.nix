let
  # RDV2 / Easy 这类板子用 PM3GENERIC，默认的 PM3RDV4 固件与它们不兼容。
  package = pkgs: pkgs.proxmark3.override { withGeneric = true; };
in
{
  aspects.darwin.proxmark3 =
    { pkgs, ... }:
    {
      environment.systemPackages = [ (package pkgs) ];
    };

  aspects.nixos.proxmark3 =
    { pkgs, ... }:
    let
      proxmark3 = package pkgs;
    in
    {
      environment.systemPackages = [ proxmark3 ];
      services.udev.packages = [ proxmark3 ];
    };
}
