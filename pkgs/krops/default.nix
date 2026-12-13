let
  lib = import ../../lib;
in

{ expect, nix, openssh, populate, writers }: rec {

  rebuild = {
    allocateTTY ? false,
    flake ? null,
    useNixOutputMonitor
  }:
  args: target: let
    # The flake's directory in the target directory, and the name of the
    # NixOS configuration with its #, if any.
    flakeDir = lib.head (lib.splitString "#" flake);
    flakeAttr = lib.removePrefix flakeDir flake;
  in
    runShell target { inherit allocateTTY; }
      (withNixOutputMonitor target useNixOutputMonitor /* sh */ ''
        ${lib.optionalString (flake != null) /* sh */ ''
          ${lib.shell.requireFlakes "deploying a flake"}
          ${lib.shell.urlPath}
          # A Git work tree gets deployed as such.  Anything else gets
          # deployed as path:, not just by its path, which Nix takes for the
          # enclosing Git work tree, if any.  Nix refuses URLs with symlinks
          # on the way, which the target directory may be, or the source.
          flake=$(readlink -f ${lib.escapeShellArg "${target.path}/${flakeDir}"})
          if test -e "$flake"/.git; then
            if test -e "$flake"/.gitmodules; then
              flake=git+file:$(url_path "$flake")?submodules=1
            else
              flake=git+file:$(url_path "$flake")
            fi
          else
            flake=path:$(url_path "$flake")
          fi
        ''}
        NIX_PATH=${lib.escapeShellArg target.path} \
        ${lib.optionalString (allocateTTY && lib.isLocalTarget target)
          # Without ssh, which allocates the terminal on remote targets.
          "${expect}/bin/unbuffer"} \
        nixos-rebuild ${lib.escapeShellArgs args} ${
          if flake != null then
            ''--flake "$flake"${lib.escapeShellArg flakeAttr}''
          else
            # nixos-rebuild deploys /etc/nixos/flake.nix if it exists.  Any
            # nixos-rebuild doing so supports --no-flake.
            "$(test -e /etc/nixos/flake.nix && echo --no-flake)"
        }
      '');

  runShell = target: {
    allocateTTY ? false
  }: command:
    let
      command' = /* sh */ ''
        ${lib.optionalString target.sudo "sudo"} \
        /bin/sh -c ${lib.escapeShellArg command}
      '';
    in
      if lib.isLocalTarget target
      then command'
      else
        writers.writeDash "krops.${target.host}.${lib.firstWord command}" ''
          exec ${openssh}/bin/ssh ${lib.escapeShellArgs (lib.flatten [
            (lib.mkUserPortSSHOpts target)
            (if allocateTTY then "-t" else "-T")
            target.extraOptions
            target.host
            command'
          ])}
        '';

  withNixOutputMonitor = target: mode_: command: let
    mode =
      lib.getAttr (lib.typeOf mode_)  {
        bool = lib.toJSON mode_;
        string = mode_;
      };
  in /* sh */ ''
    printf '# use nix-output-monitor: %s\n' ${lib.escapeShellArg mode} >&2
    ${lib.getAttr mode rec {
      opportunistic = /* sh */ ''
        if command -v nom >/dev/null; then
          ${optimistic}
        else
          ${false}
        fi
      '';
      # The command's exit status, not nom's, which would be the
      # pipeline's, comes back through file descriptor 3, since /bin/sh may
      # lack pipefail.  The command runs in a subshell of its own, not in a
      # condition, which would turn off set -e for all of it, with set -e if
      # it's on here, which a command substitution in bash turns off, and
      # without file descriptor 3.  Its status gets passed on after it ends,
      # so an EXIT trap the command sets doesn't replace that.  nom's output
      # goes where it went before, file descriptor 4.
      optimistic = /* sh */ ''
        exec 4>&1
        krops_flags=$-
        krops_status=$(
          { (
              set +e
              (
                case $krops_flags in *e*) set -e ;; esac
                ${command}
              ) 3>&-
              echo "$?" >&3
            ) 2>&1 4>&- | if nom >&4 4>&-; then :; fi; } 3>&1
        )
        exec 4>&-
        (exit "''${krops_status:-1}")
      '';
      pessimistic = /* sh */ ''
        NIX_PATH=${lib.escapeShellArg target.path} \
        nix-shell -p nix-output-monitor --run ${lib.escapeShellArg optimistic}
      '';
      true = /* sh */ ''
        if command -v nom >/dev/null; then
          ${optimistic}
        else
          ${pessimistic}
        fi
      '';
      false = command;
    }}
  '';

  writeCommand = name: {
    command ? (targetPath: "echo ${targetPath}"),
    backup ? false,
    force ? false,
    allocateTTY ? false,
    prune ? false,
    source,
    target
  }: let
    target' = lib.mkTarget target;
  in
    writers.writeDash name ''
      set -efu
      ${populate { inherit backup force prune source; target = target'; }}
      ${runShell target' { inherit allocateTTY; } (command target'.path)}
    '';

  writeDeploy = name: {
    allocateTTY ? false,
    backup ? false,
    buildTarget ? null,
    crossDeploy ? false,
    fast ? null,
    flake ? null,
    force ? false,
    operation ? "switch",
    prune ? false,
    source,
    target,
    useNixOutputMonitor ? "opportunistic"
  }: let
    buildTarget' =
      if buildTarget == null
        then target'
        else lib.mkTarget buildTarget;
    target' = lib.mkTarget target;
    # A host as nixos-rebuild takes it.  Without a user, ssh decides.
    userHost = target:
      lib.optionalString (target.user != null && target.user != "")
        "${target.user}@" +
      target.host;
    # The source's generated flake, if it draws inputs from other sources.
    flake' = let
      name = lib.head (lib.splitString "#" flake);
    in
      if flake == null then null
      else if !(source ? ${name}) then
        throw "krops: flake ${name} is not a source"
      else if lib.hasGeneratedFlake source.${name} then
        ".populate/flakes/${flake}"
      else
        flake;
  in
    lib.traceIf (fast != null) "writeDeploy: it's now always fast, setting the `fast` attribute is deprecated and will be removed in future" (
      writers.writeDash name ''
        set -efu
        ${lib.optionalString (buildTarget' != target')
          (populate { inherit backup force prune source; target = buildTarget'; })}
        ${populate { inherit backup force prune source; target = target'; }}
        ${rebuild { flake = flake'; inherit allocateTTY useNixOutputMonitor; } ([
          operation
        ] ++ lib.optionals crossDeploy [
          "--no-build-nix"
        ] ++ lib.optionals (buildTarget' != target') [
          "--build-host" (userHost buildTarget')
          "--target-host" (userHost target')
        ] ++ lib.optionals (buildTarget' != target' && target'.sudo) [
          # nixos-rebuild runs on the target itself via sudo otherwise.
          "--use-remote-sudo"
        ]) buildTarget'}
      ''
    );

  writeTest = name: {
    backup ? false,
    force ? false,
    prune ? false,
    source,
    target,
    trace ? false
  }: let
    target' = lib.mkTarget target;
  in
    assert lib.isLocalTarget target';
    writers.writeDash name ''
      set -efu
      ${populate { inherit backup force prune source; target = target'; }} >&2
      NIX_PATH=${lib.escapeShellArg target'.path} \
      ${nix}/bin/nix-build \
          -A system \
          --keep-going \
          --no-out-link \
          ${lib.optionalString trace "--show-trace"} \
          '<nixpkgs/nixos>'
    '';
}
