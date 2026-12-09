{inputs, ...}: {
  # Our custom packages from the 'pkgs' directory
  additions = final: _prev: import ../pkgs final;

  modifications = final: prev: let
    unstablePkgs = inputs.nixpkgs-unstable.legacyPackages.${prev.stdenv.system};

    mkKicadX11 = name: kicadPkg: final.symlinkJoin {
      inherit name;
      paths = [ kicadPkg ];
      nativeBuildInputs = [ final.makeWrapper ];
      postBuild = ''
        wrapProgram $out/bin/kicad --set GDK_BACKEND x11
      '';
    };
  in {
    kicad-x11 = mkKicadX11 "kicad-x11" prev.kicad;
    kicad-unstable-x11 = mkKicadX11 "kicad-unstable-x11" unstablePkgs.kicad;

    # nixpkgs fetches vcv-rack's pffft dependency from the jpommier/pffft
    # Bitbucket repo, which has been deleted (HTTP 410), so the build fails
    # while fetching sources. VCV Rack publishes the same snapshot on its own
    # download server; the archive unpacks to the identical recursive hash, so
    # only the download URL changes.
    vcv-rack = prev.vcv-rack.override {
      fetchFromBitbucket = args:
        if (args.owner or "") == "jpommier" && (args.repo or "") == "pffft" then
          prev.fetchzip {
            url = "https://vcvrack.com/downloads/dep/pffft.zip";
            hash = "sha256-gYaumUeXYf3axAexGqWI/tYBs1dyebjAESo4o/DTjCA=";
          }
        else
          prev.fetchFromBitbucket args;
    };
  };
}
