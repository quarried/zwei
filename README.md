<div align="center">
  <img src=".github/images/logo.svg" alt="Zwei logo" width="96">
  <h1>Zwei</h1>
  <p>A keyboard launcher for macOS.</p>

  [![CI](https://github.com/quarried/zwei/actions/workflows/ci.yml/badge.svg)](https://github.com/quarried/zwei/actions/workflows/ci.yml)
  ![Rust 1.88+](https://img.shields.io/badge/Rust-1.88%2B-dea584?logo=rust&logoColor=white)
  ![Swift 6.2](https://img.shields.io/badge/Swift-6.2-f05138?logo=swift&logoColor=white)
  ![macOS 26](https://img.shields.io/badge/macOS-26-000000?logo=apple&logoColor=white)
  [![License: MIT](https://img.shields.io/badge/License-MIT-blue)](LICENSE)
</div>

## Usage

Run the install command from [zwei.cesa.casa](https://zwei.cesa.casa) in Terminal. It prefers a signed release for your Mac and builds from source when no archive is available.

```sh
curl -qfsSL --proto '=https' https://zwei.cesa.casa/install.sh | sh
```

On first launch, choose which features can access your Mac. You can skip every permission and review them later from the Zwei menu bar icon.

### Upgrading from 0.3.2 or earlier

If you used the website installer or built Zwei yourself, save open edits and **run this once in Terminal**. Older versions can see the update but may reject it with “requires a different source repository” because Zwei moved to `quarried/zwei`.

```sh
curl -qfsSL --proto '=https' https://raw.githubusercontent.com/quarried/zwei/v0.3.3/site/install.sh | sh
```

The installer builds Zwei on your Mac, keeps your configuration and restarts the app. macOS may ask for permissions again.

Run `zwei --version` to verify the installation. From 0.3.3 onward, use **Update Zwei** or `zwei update`. If Homebrew manages your installation, use `brew upgrade --cask zwei` instead.

### From source

You need macOS 26, Xcode 26 (or its Command Line Tools) and Rust 1.88 or later with the `rust-docs` component.

```sh
git clone https://github.com/quarried/zwei
cd zwei
scripts/dev bundle --install
```

Remove Zwei with `zwei uninstall` (add `--purge` to also move your settings and data to the Trash).

## Screenshots

<table>
  <tr>
    <td width="50%"><img src=".github/images/launcher.png" alt="Launcher with System Information, System Settings and Safari as the top results for s" width="100%"><br><b>Launcher</b><br>Press Command-Space, type an app or command, and press Return.</td>
    <td width="50%"><img src=".github/images/switcher.png" alt="App switcher with System Settings selected, then Finder, Preview and Notes" width="100%"><br><b>Switcher</b><br>Command-Tab between apps, with optional window previews.</td>
  </tr>
  <tr>
    <td width="50%"><img src=".github/images/folder.png" alt="Launcher listing the contents of a folder: an image, a text file and a subfolder" width="100%"><br><b>Files</b><br>Browse folders from the launcher with the arrow keys.</td>
    <td width="50%"><img src=".github/images/workflow.png" alt="Workflow graph that opens Safari on the left and Notes on the right when a hotkey is pressed" width="100%"><br><b>Workflows</b><br>Connect blocks in a graph, or edit the workflow as Lua.</td>
  </tr>
  <tr>
    <td width="50%"><img src=".github/images/designer.png" alt="Form designer showing a Project Intake form, with column properties in the inspector" width="100%"><br><b>Form designer</b><br>Design a form for a workflow.</td>
  </tr>
</table>

For help, type `?` in the launcher.

## Static hosting

Run `make site` and upload the contents of `dist/site/` to the static host for `zwei.cesa.casa`. To use another host or a project subdirectory, set `SITE_URL` when building, e.g. `make site SITE_URL=https://quarried.github.io/zwei/`.

`make pages` builds and publishes only the static files to the `gh-pages` branch of `origin`. In GitHub Pages, publish from the root of that branch. Set the custom domain before pointing its CNAME to `quarried.github.io`, then enable HTTPS.

## License

[MIT](LICENSE)
