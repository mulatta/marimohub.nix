{ pkgs }:
_: {
  onSchedule.update-marimohub = {
    when = {
      hour = 3;
      minute = 17;
    };
    outputs.effects.update-marimohub =
      pkgs.runCommand "effect-update-marimohub"
        {
          __nixbot_effect_checkout = true;
          nativeBuildInputs = [
            pkgs.cacert
            pkgs.gh
            pkgs.git
            pkgs.jq
            pkgs.nix
            pkgs.nix-update
          ];
          secretsMap = builtins.toJSON { git.type = "GitToken"; };
        }
        ''
          set -euo pipefail
          export HOME=/build/home
          mkdir -p "$HOME"
          export NIX_CONFIG="experimental-features = nix-command flakes"
          GH_TOKEN=$(jq -r '.git.data.token' "$HERCULES_CI_SECRETS_JSON")
          export GH_TOKEN
          git config --global user.name "mulatta-nixbot[bot]"
          git config --global user.email "353212200+mulatta-nixbot[bot]@users.noreply.github.com"
          git config --global safe.directory '*'
          cd "$NIXBOT_EFFECT_CHECKOUT"

          old=$(nix eval --raw .#marimohub.version)
          nix-update --flake marimohub
          nix-update --flake --version skip mohub
          if git diff --quiet; then
            echo "marimohub $old is up to date"
            exit 0
          fi

          new=$(nix eval --raw .#marimohub.version)
          title="marimohub: $old -> $new"
          body="https://github.com/marimo-team/marimohub/compare/v$old...v$new"
          branch=update/marimohub
          git checkout -B "$branch"
          git commit -am "$title" -m "$body"
          git push -f origin "$branch"

          pr=$(gh pr list --head "$branch" --state open --json number --jq '.[0].number // empty')
          if [ -n "$pr" ]; then
            gh pr edit "$pr" --title "$title" --body "$body"
          else
            gh pr create --head "$branch" \
              --title "$title" \
              --body "$body" \
              --label dependencies
          fi
        '';
  };
}
