# https://github.com/NixOS/nixpkgs/issues/355181#issuecomment-3595404667
{ lib, stdenv, requireFile, autoPatchelfHook, unzip, openjdk, python3, writeShellScript, buildFHSEnv, libusb1, glib, zlib, libkrb5, openssl, libx11, icoutils, qt6Packages, gtk3, pcsclite, wrapGAppsHook3, makeWrapper, copyDesktopItems, makeDesktopItem}:

let
  pname = "stm32cubeprog";
  version = "2.24.0";
  jdk = openjdk.override (
    lib.optionalAttrs stdenv.hostPlatform.isLinux {
      enableJavaFX = true;
    }
  );
in
stdenv.mkDerivation {
  inherit version pname;

  # ST's udev rules go to a separate output so they don't collide with
  # stlink's 49-stlinkv*.rules when both are in home.packages/systemPackages
  # (buildEnv hard-errors on duplicate paths).
  outputs = [ "out" "udev" ];

  src = requireFile rec {
    name = "SetupSTM32CubeProgrammer_2.24.0_linux-x86_64.zip";
    url = "https://www.st.com/en/development-tools/stm32cubeprog.html";
    sha256 = "0xhz1y7gnc0bipg89q3ybrwdk38pylqhlkx35s2m145g68chal64";
    message = ''
      STM32CubeProgrammer must be downloaded manually from STMicroelectronics.

      1. Visit https://www.st.com/en/development-tools/stm32cubeprog.html
      2. Download "STM32CubeProgrammer for Linux" (you may need an ST account).
      3. Add the zip to the Nix store:

         nix-store --add-fixed sha256 ${name}
    '';
  };

  nativeBuildInputs = [
    jdk
    unzip
    qt6Packages.wrapQtAppsHook
    wrapGAppsHook3
    copyDesktopItems
    autoPatchelfHook
    icoutils
    python3
  ];

  buildInputs = [
    jdk
    libusb1
    glib
    zlib
    libkrb5
    openssl
    pcsclite
    libx11
    qt6Packages.qtbase
    qt6Packages.qtserialport
    qt6Packages.qtwayland
    gtk3
  ];

  unpackCmd = ''
    unzip -d stm32cubeprg $curSrc SetupSTM32CubeProgrammer-${version}.exe
    mkdir -p stm32cubeprg/jre/bin
    touch stm32cubeprg/jre/bin/java
  '';

  postUnpack = ''
    # ST 2.24.0 added a GUI-only Shortcut panel (ShortcutProgrammerPanel)
    # without its console counterpart, so unattended installs fail with
    # "Console implementation not found for panel". Supply a no-op console
    # panel (shortcuts are meaningless in a sandbox; the desktop item below
    # provides integration) and append its class to the installer jar.
    # The .exe is an IzPack jar with a PE preamble: append with Python's
    # zipfile, which preserves the preamble and every existing entry.
    # (`jar uf` corrupts the polyglot; rebuilding from an extracted tree is
    # lossy because org/apache/commons/compress is both a class directory
    # and a nested jar file entry.)
    setupExe="stm32cubeprg/SetupSTM32CubeProgrammer-${version}.exe"
    mkdir -p shortcut-stub/com/st/CustomPanels
    cat > shortcut-stub/com/st/CustomPanels/ShortcutProgrammerConsolePanel.java <<'JAVA'
    package com.st.CustomPanels;

    import com.izforge.izpack.api.data.InstallData;
    import com.izforge.izpack.api.handler.Prompt;
    import com.izforge.izpack.api.resource.Resources;
    import com.izforge.izpack.installer.console.ConsolePanel;
    import com.izforge.izpack.installer.data.UninstallData;
    import com.izforge.izpack.installer.event.InstallerListeners;
    import com.izforge.izpack.installer.panel.PanelView;
    import com.izforge.izpack.panels.shortcut.ShortcutConsolePanel;
    import com.izforge.izpack.util.Console;
    import com.izforge.izpack.util.Housekeeper;
    import com.izforge.izpack.util.PlatformModelMatcher;
    import com.izforge.izpack.util.TargetFactory;
    import java.util.Properties;

    public class ShortcutProgrammerConsolePanel extends ShortcutConsolePanel {
      public ShortcutProgrammerConsolePanel(InstallData installData, Resources resources,
          UninstallData uninstallData, Housekeeper housekeeper, TargetFactory targetFactory,
          InstallerListeners listeners, PlatformModelMatcher platformModelMatcher, Prompt prompt,
          PanelView<ConsolePanel> view) {
        super(installData, resources, uninstallData, housekeeper, targetFactory, listeners,
            platformModelMatcher, prompt, view);
      }

      @Override
      public boolean run(InstallData installData, Console console) {
        return true;
      }

      @Override
      public boolean run(InstallData installData, Properties properties) {
        return true;
      }
    }
    JAVA
    javac -cp "$setupExe" -d shortcut-stub-classes \
      shortcut-stub/com/st/CustomPanels/ShortcutProgrammerConsolePanel.java
    python3 - "$setupExe" \
      shortcut-stub-classes/com/st/CustomPanels/ShortcutProgrammerConsolePanel.class <<'PY'
    import sys, zipfile
    exe, cls = sys.argv[1], sys.argv[2]
    with open(cls, "rb") as f:
      data = f.read()
    with zipfile.ZipFile(exe, "a") as z:
      z.writestr("com/st/CustomPanels/ShortcutProgrammerConsolePanel.class", data)
    PY
  '';

  dontWrapGApps = true;

  postFixup = ''
    wrapGApp $out/bin/${pname}
  '';

  installPhase =
    let
      installEnv = buildFHSEnv {
        name = "installer-env";
        targetPkgs = pkgs: with pkgs; [ jdk ];
        runScript = "java";
      };
    in
    ''
      runHook preInstall

      ${installEnv}/bin/${installEnv.name} -jar -DINSTALL_PATH=stm32cubeprg SetupSTM32CubeProgrammer-${version}.exe -options-system
      rm -rf stm32cubeprg/bin/jre

      mkdir -p $out
      mv ./stm32cubeprg/* $out

      mkdir newjar
      cd newjar
      jar -xf $out/bin/STM32CubeProgrammerLauncher
      jar -cfm $out/bin/STM32CubeProgrammerLauncher META-INF/MANIFEST.MF .
      cd ..

      mkdir icons/
      icotool -x $out/util/Programmer.ico -o icons/
      for png in icons/*.png; do
        [ -f "$png" ] || continue
        size=$(basename "$png" | sed -E 's/.*_([0-9]+)x[0-9]+x[0-9]+\.png/\1/')
        [ -n "$size" ] || continue
        dest=$out/share/icons/hicolor/"$size"x"$size"/apps
        mkdir -p "$dest"
        mv "$png" "$dest/${pname}.png"
      done

      # Move udev rules out of the default output. They conflict with stlink's
      # rules, and are opt-in via services.udev.packages = [ pkgs.stm32cubeprogrammer.udev ].
      mkdir -p $udev/lib/udev
      mv $out/Drivers/rules $udev/lib/udev/rules.d

      # CLI tools are already ELF executables that invoke Java internally
      # Just preserve them as-is; the .exe suffix is from the installer
      mv $out/bin/STM32_Programmer_CLI $out/bin/STM32_Programmer_CLI.exe
      mv $out/bin/STM32_SigningTool_CLI $out/bin/STM32_SigningTool_CLI.exe
      mv $out/bin/STM32_KeyGen_CLI $out/bin/STM32_KeyGen_CLI.exe
      # IzPack does not preserve executable bits reliably.
      chmod +x $out/bin/STM32_Programmer_CLI.exe $out/bin/STM32_SigningTool_CLI.exe \
        $out/bin/STM32_KeyGen_CLI.exe 2>/dev/null || true

      # Create simple shell script wrappers that execute the ELF binaries directly
      cat > $out/bin/STM32_Programmer_CLI << EOF
#!/bin/sh
exec $out/bin/STM32_Programmer_CLI.exe "\$@"
EOF
      chmod +x $out/bin/STM32_Programmer_CLI

      cat > $out/bin/STM32_SigningTool_CLI << EOF
#!/bin/sh
exec $out/bin/STM32_SigningTool_CLI.exe "\$@"
EOF
      chmod +x $out/bin/STM32_SigningTool_CLI

      cat > $out/bin/STM32_KeyGen_CLI << EOF
#!/bin/sh
exec $out/bin/STM32_KeyGen_CLI.exe "\$@"
EOF
      chmod +x $out/bin/STM32_KeyGen_CLI

      makeWrapper ${installEnv}/bin/${installEnv.name} $out/bin/${pname} --add-flags "-jar $out/bin/STM32CubeProgrammerLauncher"

      runHook postInstall
    '';

  autoPatchelfIgnoreMissingDeps = [
    "libSTLinkUSBDriver.so"
    "libhsmp11.so"
    "libcrypto.so.1.0.0"
    "libQt5Core.so.5"
    "libQt6WaylandEglClientHwIntegration.so.6"
  ];

  desktopItems = [
    (makeDesktopItem {
      name = pname;
      icon = pname;
      desktopName = "STM32CubeProgrammer";
      comment = "All-in-one multi-OS software tool for programming STM32 products";
      exec = pname;
      categories = [ "Development" ];
    })
  ];

  meta = with lib; {
    description = "All-in-one multi-OS software tool for programming STM32 products";
    longDescription = ''
      STM32CubeProgrammer (STM32CubeProg) is an all-in-one multi-OS
      software tool for programming STM32 products.
      It provides an easy-to-use and efficient environment for reading,
      writing, and verifying device memory through both the debug interface
      (JTAG and SWD)and the bootloader interface (UART and USB DFU, I2C, SPI, and CAN).
      STM32CubeProgrammer offers a wide range of features to program STM32 internal memories
      (such as flash, RAM, and OTP) as well as external memories.
      STM32CubeProgrammer also allows option programming and upload,
      programming content verification, and programming automation through scripting.
    '';
    homepage = "https://www.st.com/en/development-tools/stm32cubeprog.html";
    license = licenses.unfree;
    sourceProvenance = [ sourceTypes.binaryNativeCode ];
    mainProgram = "stm32cubeprog";
    platforms = [ "x86_64-linux" ];
  };
}
