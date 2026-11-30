# Block Breaker

A classic arcade brick-breaker game for iOS, designed, built and published solo.

[![Download on the App Store](https://img.shields.io/badge/App_Store-Download-0D96F6?logo=apple&logoColor=white)](https://apps.apple.com/tr/app/block-breaker/id6786588891)

## Features

- Classic paddle-and-ball brick-breaking gameplay built on SpriteKit physics
- Custom UI and App Store branding assets
- Banner and rewarded ads via Google Mobile Ads

## Tech Stack

- **Swift**, **SpriteKit** and **UIKit**
- **Google Mobile Ads SDK** via Swift Package Manager
- TestFlight and App Store Connect release flow

## Getting Started

```bash
cp Config/Secrets.example.xcconfig Config/Secrets.xcconfig
open BlokKirici.xcodeproj
```

`Secrets.example.xcconfig` contains Google's official AdMob test IDs, so the project builds and shows test ads out of the box. `Config/Secrets.xcconfig` is git-ignored; put your own AdMob IDs there.

> The internal project name `BlokKirici` is Turkish for "Block Breaker".

## Author

Neslihan Baysal · [LinkedIn](https://www.linkedin.com/in/neslihan-baysal)
