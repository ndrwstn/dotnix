# LTeX+ fork pin

## Why

Nixvim's `ltex_plus` server uses a personal LTeX+ fork so USLEGAL LaTeX
documents can use the inline command action for `\brackets[]`. The fork's
inline-argument feature has been reviewed and accepted for production use.
Nothing else about the LTeX+ setup (LanguageTool HTTP endpoint, English
language, save-triggered checks, enabled filetypes, Trouble integration, or
USLEGAL diagnostic policy) changes.

## Pinned release

Release tag `19.0.1-alpha.ndrwstn.1` of
`https://github.com/ndrwstn/ltex-ls-plus`.

The platform-independent release archive is used:

- Asset: `ltex-ls-plus-19.0.1-alpha.tar.gz`
- URL: `https://github.com/ndrwstn/ltex-ls-plus/releases/download/19.0.1-alpha.ndrwstn.1/ltex-ls-plus-19.0.1-alpha.tar.gz`
- SHA-256 (SRI): `sha256-xFUvTKIz/rzwS8F7wG50E3ecmU87k0ZMzd/+oPDQuRI=`

Do not use the `-mac-*` asset or a local `target/` Maven build.

## Where the override lives

The override is defined in
`users/austin/nixvim/ltex-ls-plus-fork.nix` as
`pkgs.ltex-ls-plus.overrideAttrs`, replacing only `version` and `src` so the
pinned Nixpkgs install logic and Java wrapper remain intact. It is imported by
`users/austin/nixvim/plugins.nix` and assigned to
`plugins.lsp.servers.ltex_plus.package`. There is intentionally no global
overlay.

## Updating the release

1. Publish a new release tag from the LTeX+ fork and obtain the URL of its
   platform-independent `.tar.gz` archive.
2. Verify the archive SHA-256 from the published asset, for example:
   ```sh
   nix-prefetch-url https://github.com/ndrwstn/ltex-ls-plus/releases/download/<tag>/<asset>
   nix hash convert --hash-algo sha256 --to sri <base32-hash>
   ```
3. Update `version`, `url`, and `hash` in
   `users/austin/nixvim/ltex-ls-plus-fork.nix`.
4. Rebuild Nixvim and confirm the generated LSP command points at the new
   version.

## Returning to stock Nixpkgs LTeX+

Once the inline-argument feature lands upstream:

1. In `users/austin/nixvim/plugins.nix`, remove the
   `ltexPlus = import ./ltex-ls-plus-fork.nix { inherit pkgs; };` binding and
   change `package = ltexPlus;` back to `pkgs."ltex-ls-plus";`.
2. Delete `users/austin/nixvim/ltex-ls-plus-fork.nix` (and this document).
3. Keep the `latex.commands` setting if upstream uses the same configuration
   name; otherwise adjust it to the upstream action name.
