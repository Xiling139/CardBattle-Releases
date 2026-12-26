# CardBattle

CardBattle is a desktop card battler with offline CPU, local two-player, and online modes.

## Downloads

- **Stable.** [CardBattle 0.20.0](https://github.com/Xiling139/CardBattle-Releases/releases/latest) is the current stable build for regular play.
- **Unstable development previews.** [CardBattle 0.29.0](https://github.com/Xiling139/CardBattle-Releases/releases/tag/v0.29.0) is the latest development preview for 0.30.0. Earlier builds are available in the [release archive](https://github.com/Xiling139/CardBattle-Releases/releases).

## Release cadence

In the 0.x series, a minor version ending in 0 marks a medium-sized update. Examples include 0.10.0, 0.20.0, and 0.30.0.

A minor version ending in 1 through 9 is a development milestone for the next medium-sized update. For example, 0.21.x through 0.29.x are development versions leading up to 0.30.0. Some development version numbers may be skipped.

## Running the game

### Windows x64 portable ZIP

Download the ZIP, extract everything, then double-click `CardBattle.exe` in the extracted folder. The ZIP includes Eclipse Temurin Java 25.

- [Stable 0.20.0 Windows ZIP](https://github.com/Xiling139/CardBattle-Releases/releases/download/v0.20.0/CardBattle-0.20.0-Windows-x64.zip)
- [Development 0.29.0 Windows ZIP](https://github.com/Xiling139/CardBattle-Releases/releases/download/v0.29.0/CardBattle-0.29.0-Windows-x64.zip)

New releases from 0.24.1 include a Windows x64 portable ZIP and its SHA-256 checksum.

### JAR and server commands

For the JAR download, use Java 25. Open a terminal in the download folder and run the following command with the filename you downloaded.

```powershell
java -jar .\CardBattle-0.20.0.jar
```

For online play, use clients and a server that support the same protocol version. Each release lists its protocol and includes the downloadable JAR.

## Official online servers

The official endpoint, `https://cards.xilingmc.org`, serves the latest stable release and the latest development release. Both players should use the same release to play together.

| Channel | Server version | Network protocol |
| --- | --- | --- |
| Stable | 0.20.0 | 13 |
| Development | 0.29.0 after the host upgrade | 19 |

The latest development build uses protocol 19 for formation swaps. Both players need a matching server. Until the official host upgrades, you can play offline or host your own server.

When a new release replaces either channel, the previous release remains available for download. To play an older release online, host a server with its JAR and have both players use that same release.

For offline playtesting in 0.29.0, run `java -jar CardBattle-0.29.0.jar local --dev` or `java -jar CardBattle-0.29.0.jar cpu --dev`. Developer mode starts with 150 gold, six deployment slots and early access to high-cost cards.

The 0.25.0 release also includes a separate [Dawn Swordsman 3D replay](https://github.com/Xiling139/CardBattle-Releases/releases/download/v0.25.0/CardBattle-0.25.0-3D-Replay-Windows-x64.zip). Extract the replay ZIP and run `Run-3D-Replay.cmd` with Java 25. The `CARDBATTLE_JAVA` environment variable can point to the `java.exe` included in the portable game ZIP.

## Host a multiplayer server

These examples use 0.22.3. Replace the filename with the JAR for the release you want to play. The included console client accepts a custom server address, which lets players connect even in releases whose desktop interface only offers the official endpoint.

### On the same local network

1. On the host, prepare a PKCS#12 file (`server.p12`) containing a TLS certificate and its private key. The certificate must cover the LAN hostname or IP address players will enter, and both players' Java installations must trust it.
2. Start the server in PowerShell. Allow incoming TCP traffic on port 8443 from the local network in the host firewall.

   ```powershell
   $secret = Read-Host 'PKCS#12 password' -AsSecureString
   $env:CARDBATTLE_TLS_PASSWORD = [System.Net.NetworkCredential]::new('', $secret).Password
   try {
       java -jar .\CardBattle-0.22.3.jar server --bind 0.0.0.0 --port 8443 --keystore .\server.p12
   } finally {
       Remove-Item Env:CARDBATTLE_TLS_PASSWORD
   }
   ```

3. Both players run the following command with the host's actual LAN address. Use the hostname instead if the certificate covers that hostname.

   ```powershell
   java -jar .\CardBattle-0.22.3.jar console https://192.168.1.10:8443
   ```

### Over the internet with a temporary tunnel

1. On the host, start the server in one terminal. It listens on `127.0.0.1` by default.

   ```powershell
   java -jar .\CardBattle-0.22.3.jar server 8765
   ```

2. Install [cloudflared](https://developers.cloudflare.com/tunnel/get-started/quick-tunnels/) and run this in a second terminal on the same computer. This method works without router port forwarding.

   ```powershell
   cloudflared tunnel --url http://127.0.0.1:8765
   ```

3. Share the generated `https://…trycloudflare.com` address with the other player. Anyone with the URL can reach the service while the tunnel runs. Both players start the console client with the generated address in place of the example.

   ```powershell
   java -jar .\CardBattle-0.22.3.jar console https://example.trycloudflare.com
   ```

### Create and join a room

In the console, the first player enters `create Alice` and shares the room ID. The second player enters `join ROOM_ID Bob`, replacing `ROOM_ID` with the shared ID. Keep recovery keys private. Enter `help` to see the available commands. Keep the server and any tunnel running until both players finish.
