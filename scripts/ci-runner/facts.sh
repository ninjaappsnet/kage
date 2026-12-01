#!/bin/zsh
# Prints what a Mac has for the org's self-hosted jobs, one key=value per line (read by fleet_requirements.py).
export PATH=/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH
echo "xcode=$(xcodebuild -version 2>/dev/null | head -1)"
xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1 && echo "first_launch=done" || echo "first_launch=pending"
metal_mounts=(/private/var/run/com.apple.security.cryptexd/mnt/com.apple.MobileAsset.MetalToolchain-v*(N))
(( $#metal_mounts )) && echo "metal=installed" || echo "metal=missing"
echo "ios_runtimes=$(xcrun simctl list runtimes 2>/dev/null | sed -nE 's/^iOS ([0-9.]+) .*- com.apple.CoreSimulator.SimRuntime.*/\1/p' | sort -u | paste -sd, -)"
for nvm_node in $HOME/.nvm/versions/node/*/bin(N); do PATH=$nvm_node:$PATH; done
for tool in xcodegen node gh jq; do command -v $tool >/dev/null && echo "$tool=yes" || echo "$tool=no"; done
[ -x /opt/homebrew/opt/openjdk@17/bin/java ] && echo "jdk17=yes" || echo "jdk17=no"
sdk=/opt/homebrew/share/android-commandlinetools
echo "android=$(cd $sdk 2>/dev/null && ls -d platforms/* build-tools/* ndk/* cmake/* 2>/dev/null | paste -sd, -)"
echo "free_gb=$(df -g / | awk 'NR==2 {print $4}')"
mount_of() { df -P "$1/" 2>/dev/null | awk 'NR==2 { $1=$2=$3=$4=$5=""; sub(/^ +/, ""); print }'; }
home_mount=$(mount_of $HOME)
external=()
for p in $HOME/Library/Developer/*(N) $HOME/Library/Caches/org.swift.swiftpm(N) $HOME/Library/org.swift.swiftpm(N) $HOME/Library/Caches/com.apple.dt.*(N) \
  $HOME/.local/share/mise(N) $HOME/actions-runner-1(N); do
  [[ "$(mount_of $p)" == "$home_mount" ]] || external+=("~${p#$HOME}")
done
echo "external_dev=${(j:,:)external}"
