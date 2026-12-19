#!/bin/bash
set -euo pipefail

# Icon Composer applies its own outer mask and padding.
mkdir -p build/AppIcon.icon/Assets build/catalog
cp Assets/icon.json build/AppIcon.icon/
for name in Light Dark; do
    sips -c 824 824 "build/$name.iconset/icon_512x512@2x.png" \
        --out "build/AppIcon.icon/Assets/$name.png"
    sips -z 1024 1024 "build/AppIcon.icon/Assets/$name.png"
done
xcrun actool build/AppIcon.icon --compile build/catalog --app-icon AppIcon \
    --platform macosx --target-device mac --minimum-deployment-target 14.2 \
    --output-partial-info-plist build/catalog/metadata.plist
test -s build/catalog/Assets.car
