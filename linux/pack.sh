#!/bin/sh
# Makes the deb and the AppImage from build/linux/x64/release/bundle into out/.
set -e
v=$(grep '^version:' pubspec.yaml | sed 's/version: *//; s/+.*//')
bundle=build/linux/x64/release/bundle
mkdir -p out
rm -rf build/pack && mkdir -p build/pack
strip --strip-unneeded $bundle/lib/librust_lib_yfgo.so || true

deb=build/pack/deb
mkdir -p $deb/DEBIAN $deb/opt/yfgo $deb/usr/bin $deb/usr/share/applications $deb/usr/share/mime/packages
cp -R $bundle/. $deb/opt/yfgo/
ln -s /opt/yfgo/yfgo $deb/usr/bin/yfgo
cp linux/io.github.qap1.yfgo.desktop $deb/usr/share/applications/
for n in 64 128 256 512; do
  mkdir -p $deb/usr/share/icons/hicolor/${n}x$n/apps
  cp linux/icons/$n.png $deb/usr/share/icons/hicolor/${n}x$n/apps/io.github.qap1.yfgo.png
done
cat > $deb/DEBIAN/control <<C
Package: yfgo
Version: $v
Section: utils
Priority: optional
Architecture: amd64
Depends: libgtk-3-0 | libgtk-3-0t64, libvulkan1, libstdc++6, libgstreamer1.0-0, libgstreamer-plugins-base1.0-0
Recommends: gstreamer1.0-plugins-good, mesa-vulkan-drivers, geoclue-2.0, speech-dispatcher
Installed-Size: $(du -sk $deb/opt | cut -f1)
Maintainer: The yfgo project <noreply@github.com>
Homepage: https://github.com/qa-p1/yfgo
Description: Free private maps that work without internet
 Search, directions and guidance for walking, driving, cycling and public transport.
 Nothing about you leaves this computer.
C
dpkg-deb --root-owner-group --build $deb "out/yfgo-$v-linux-amd64.deb"

app=build/pack/yfgo.AppDir
mkdir -p $app
cp -R $bundle/. $app/
cp linux/io.github.qap1.yfgo.desktop $app/
cp linux/icons/256.png $app/io.github.qap1.yfgo.png
cat > $app/AppRun <<'R'
#!/bin/sh
exec "$(dirname "$(readlink -f "$0")")/yfgo" "$@"
R
chmod +x $app/AppRun
tool=build/pack/appimagetool
curl -fsSL -o $tool https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage
chmod +x $tool
ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 $tool --no-appstream $app "out/yfgo-$v-linux-x86_64.AppImage"
ls -la out
