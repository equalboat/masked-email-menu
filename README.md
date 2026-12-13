# Masked Email menu bar app

Create a [Fastmail Masked Email](https://www.fastmail.com/features/masked-email/)
address from the macOS menu bar. The new address is copied to your clipboard.

This is an unofficial project. It is not affiliated with or endorsed by Fastmail.

## Features

- **New Masked Email:** one click, address on the clipboard
- **New with Label…:** tag the address with a website or a note
- **Recent Addresses:** the last eight, click to copy
- **Open at Login**

## Requirements

- macOS 14 or later
- Xcode or the Command Line Tools with Swift 6
- A Fastmail account with Masked Email

## Install

```sh
git clone https://github.com/equalboat/masked-email-menu.git
cd masked-email-menu
./build.sh install
```

This builds the app, copies it to `~/Applications` and opens it. Run
`./build.sh` to build without installing.

## Set up

On first launch the app asks for a Fastmail API token.

1. In Fastmail, open **Settings → Privacy & Security → Manage API tokens**.
2. Create a token with **Masked Email** access only.
3. Paste it into the app and click **Save**.

## What is stored

- Your API token is kept in your login Keychain.
- Recent addresses and their labels are stored unencrypted in
  `~/Library/Preferences/local.masked-email-menu.plist`.
- The app's only network requests go to Fastmail.

## Uninstall

Turn off **Open at Login**, quit the app, then:

```sh
rm -rf ~/Applications/"Masked Email.app"
security delete-generic-password -s local.masked-email-menu
defaults delete local.masked-email-menu
```

Then revoke the token in Fastmail.

## License

[MIT](LICENSE). The mask icon is
[venetian-mask](https://lucide.dev/icons/venetian-mask) from Lucide, under the
[ISC License](assets/LUCIDE-LICENSE).
