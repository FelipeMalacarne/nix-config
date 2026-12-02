---
name: nix-flake-development
description: Create or refactor project Nix flakes for development shells, packages, overlays, and checks. Use when composing per-system outputs, packaging a CLI for reuse, or adding another flake's tool to a dev shell.
---

# Develop project Nix flakes

## Structure the flake by platform

- Follow the repository's existing flake structure. For new personal project shells, start from the `dev-shell` template in Felipe's `nix-config` checkout with `nix flake init -t /path/to/nix-config#dev-shell`. In flake-parts, define platform-specific outputs in `perSystem` and reuse its `pkgs`.
- In a plain flake, select supported systems once and build the outputs with `nixpkgs.lib.genAttrs` or map over the selected entries of `nixpkgs.legacyPackages`.
- Share a single `pkgs.mkShell` definition across platforms. Use `packages` for toolchain commands and `env` for their environment settings. Keep platform handling at package-set creation or inside the recipe that needs it.
- Derive supported systems from the toolchain and available upstream artifacts. Preserve any platform-specific nixpkgs pin required by an existing output.

## Expose one package recipe

- For a reusable tool, put the derivation in a `package.nix` callable with `callPackage`. Use `stdenv.hostPlatform.system` to select prebuilt assets inside the recipe. Keep their version and fixed-output hashes together in the release metadata.
- Publish existing named and default package outputs from the same recipe. For a CLI, set `meta.mainProgram` so `nix run` can resolve its executable.
- Expose an overlay when downstream projects need the package as a regular nixpkgs attribute.

  ```nix
  overlays.default = final: _prev: {
    example-cli = final.callPackage ./package.nix { };
  };
  ```

- The producer can use the same overlay to instantiate its own packages. This exercises the overlay through the usual build and run commands.

## Use the caller's package set

Apply the overlay to the nixpkgs instance the consumer already configures. Pass `overlays` when the flake already imports nixpkgs. When mapping over existing package sets, use `basePkgs.extend inputs.example-cli.overlays.default`.

Use `pkgs.example-cli` in the shell or module. Keep the flake input qualified as `inputs.example-cli` so `example-cli` resolves to the package inside `with pkgs; [ ... ]`.

## Verify the entry points

- Update only the relevant lock inputs. Evaluate the declared systems with `nix flake check --all-systems --no-build`.
- Verify the shell with `nix develop -c <tool> --version` or a representative project command. For a reusable CLI, also build and run it directly with `nix run . -- --version`.
- When available, use native runners to exercise packaged binaries on each target. Evaluation checks the Nix outputs. Running the executable tests the binary and its runtime dependencies.
