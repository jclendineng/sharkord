<div align="center">
  <h1>Sharkord</h1>
  <p><strong>A lightweight, self-hosted real-time communication platform</strong></p>
  
  [![App Store](https://img.shields.io/itunes/v/6839653428?label=App%20Store)](https://apps.apple.com/app/id6839653428)
  [![License](https://img.shields.io/github/license/jclendineng/sharkord)](LICENSE)
  [![Last Commit](https://img.shields.io/github/last-commit/jclendineng/sharkord)](https://github.com/jclendineng/sharkord/commits)
  
  [![Bun](https://img.shields.io/badge/Bun-v1.4.4-green.svg)](https://bun.sh)
  [![Mediasoup](https://img.shields.io/badge/Mediasoup-v3.34.1-green.svg)](https://mediasoup.org)
</div>

[![ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/B0B71U3476)

## What is Sharkord?

> [!NOTE]
> Sharkord is in alpha stage. Bugs, incomplete features and breaking changes are to be expected.

Sharkord is a self-hosted communication platform that brings the most important Discord-like features to your own infrastructure. Voice, video, and screen sharing without the bloat or surveillance.

This is a fork of [Sharkord/sharkord](https://github.com/Sharkord/sharkord). It adds native iPhone, iPad and Mac apps and the features in [docs/features.md](docs/features.md). The apps work with upstream's server too, and a server running upstream up to 0.0.34 can [switch to this one](docs/features.md#switching-from-upstream-sharkord) and keep its data.

## Screenshots

![Sharkord Screenshot](https://i.imgur.com/urO9vKC.png)

## Features

- **Voice channels** with video and screen sharing, over a built-in mediasoup SFU
- **Text channels** grouped into categories, with threads, replies, reactions, pins and search
- **Direct messages** between members, group conversations and friends
- **Roles and permissions**, with per-channel overrides for individual roles and users
- **Custom emoji**, mentions and channel references
- **Invites** with usage limits and automatic role assignment
- **File uploads** with per-user storage quotas and signed links
- **Plugins** that extend both server and client, through the [plugin SDK](packages/plugin-sdk)
- **Polls, stickers and GIFs**, with GIFs searched through [Klipy](https://klipy.com) once an admin adds a key
- **A soundboard** for calls, with sounds included and your own uploads
- **Native iPhone, iPad and Mac apps** with push notifications, on the [App Store](https://apps.apple.com/app/id6839653428), with the code in [apps/ios](apps/ios)

This fork's additions, and how to turn each one on, are described in [docs/features.md](docs/features.md).

## Docs

This fork's features and settings are described in [docs/features.md](docs/features.md). For everything it shares with upstream, see upstream's [Documentation](https://sharkord.com/docs).

## Wanna Try It Out?

Upstream runs a Live Demo at [demo.sharkord.com](https://demo.sharkord.com). It doesn't have this fork's additions.

## Getting Started

This fork is published as a Docker image for 64-bit Intel and AMD Linux (`linux/amd64`), with the server and the web client in one:

```bash
docker run \
  -p 4991:4991/tcp \
  -p 40000:40000/tcp \
  -p 40000:40000/udp \
  -v ./data:/home/bun/.config/sharkord \
  --name sharkord \
  ghcr.io/jclendineng/sharkord:latest
```

The other image tags are listed under [Running the fork](docs/features.md#running-the-fork). Upstream's [releases](https://github.com/Sharkord/sharkord/releases) have standalone binaries for Windows, macOS and Linux, without this fork's additions.

> [!WARNING]
> Upon first launch, Sharkord creates a secret token and prints it to the console. It is both the credential that grants owner access and the key your server signs every session and file URL with, so anyone who obtains it can take ownership **and** impersonate any account. Keep it out of logs, screenshots and issue reports, store it securely, and do not lose it.

Once the server is running, open your web browser and navigate to [http://localhost:4991](http://localhost:4991) to access the Sharkord client interface. If you're running the server on a different machine, replace `localhost` with the server's IP address or domain name.

Check out upstream's [Documentation](https://sharkord.com/docs) for more detailed setup instructions, configuration options, and troubleshooting tips.

## Contributing

We welcome contributions! Please see our [Contributing Guide](CONTRIBUTING.md) for details, and [Development](DEVELOPMENT.md) for running Sharkord locally.

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

## Acknowledgments

Built with amazing open-source technologies:

- [Bun](https://bun.sh)
- [tRPC](https://trpc.io)
- [Mediasoup](https://mediasoup.org)
- [Drizzle ORM](https://orm.drizzle.team)
- [React](https://react.dev)
- [Radix UI](https://www.radix-ui.com)
- [ShadCN UI](https://ui.shadcn.com/)
- [Tailwind CSS](https://tailwindcss.com)

<div align="center">
  <p>Made with ❤️ by the Sharkord team</p>
  <p>
    <a href="https://github.com/jclendineng/sharkord">This fork</a> •
    <a href="https://github.com/jclendineng/sharkord/issues">Issues</a> •
    <a href="https://github.com/Sharkord/sharkord">Upstream</a>
  </p>
</div>
