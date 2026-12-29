shot() { screencapture -x /tmp/$1.png; echo "IMG $1 $(base64 -i /tmp/$1.png | tr -d '\n')"; }
swiftc -swift-version 5 -o m lab/m.swift && ./m
defaults write -g AppleLanguages -array ja; defaults write -g AppleLocale ja_JP
swiftc -swift-version 5 -o hand lab/hand.swift
for a in Calendar Reminders; do
  open -a $a; sleep 6; shot $a-1
  osascript -e 'tell application "System Events" to key code 36'; sleep 3; shot $a-2
  osascript -e "tell application \"System Events\" to tell process \"$a\" to keystroke \"n\" using command down"; sleep 3; shot $a-3
  osascript -e "tell application \"System Events\" to tell process \"$a\" to get {class, position, size} of every window"
done
