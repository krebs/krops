# NixOS VM tests for krops, with the VM machinery and the scenarios of
# populate's tests, in ../pkgs/populate/tests: deploy, for writeDeploy's
# arguments to nixos-rebuild, populate, for pkgs.populate, running
# populate's scenarios that expect populate to refuse its arguments, which
# pkgs.populate does during evaluation here, and the scenarios of
# populate's smoke test, with target attribute sets as mkTarget returns
# them, and pure, for pure evaluation, see ./pure.nix.  Build all with
# nix-build tests, or one with, e.g., nix-build tests -A deploy.  The
# exhaustive tests add the combinations of options that no code path tells
# apart from the ones the others cover; build them with nix-build tests -A
# exhaustive.  The tests in extra, which nix-build doesn't build either,
# are for development: the smoke test runs a few scenarios of each in a
# single VM test; build it with nix-build tests -A extra.smoke.  nix-build
# tests -A extra.only --argstr only REGEX runs the scenarios whose names
# match the regular expression REGEX, of all of populate's scenarios and
# krops' own, in a single VM test, e.g. --argstr only 'lock-hooks-.*'.
# populate's own tests run the program directly; see
# ../pkgs/populate/README.md.
{ pkgs ? import ../pkgs {}, only ? null }:

let
  inherit (pkgs) lib;
  krops = import ../lib/with.nix { inherit lib; };
  populateTests = ../pkgs/populate/tests;

  inherit (import (populateTests + "/fixtures.nix")) gitHead gitFirst;

  remoteHost = "target";

  # Targets of each kind for a path, as mkTarget returns them.
  targets = {
    local = path: krops.mkTarget "" // { host = "localhost"; inherit path; };
    remote = path: {
      user = "root"; host = remoteHost; port = null; inherit path;
      sudo = false; extraOptions = [];
    };
    sudo = path: {
      user = "deploy"; host = remoteHost; port = null; inherit path;
      sudo = true; extraOptions = [];
    };
  };

  pure = import ./pure.nix { inherit pkgs; };

  # A phase runs pkgs.populate, or writeDeploy with a stand-in for
  # nixos-rebuild, or, if deploy's pure is set, a pure evaluation: of
  # krops' lib, if it's lib, or of writeDeploy, if it's deploy, running
  # what that makes.
  run = {
    source, backup, force, prune, deploy, targetKind, targetPath,
  }: let
    args = {
      inherit source backup force prune;
      target = targets.${targetKind} targetPath;
    };
    deployArgs = args // { useNixOutputMonitor = false; } // deploy;
  in
    if deploy == null then pkgs.populate args
    else if deploy.pure or null == "lib" then pure.lib
    else if deploy.pure or null == "deploy" then
      pure.deploy (removeAttrs deployArgs [ "pure" ])
    else pkgs.krops.writeDeploy "deploy" deployArgs;

  builderArgs = {
    inherit lib run;
    inherit (krops) evalSource;
    checksDuringEvaluation = true;
    url = "http://deployer:8000";
    gitUrl = "git://deployer/gitsrc.git";
    inherit remoteHost;
    agePath = "${pkgs.age}/bin/age";
    inherit gitHead gitFirst;
    rsyncVersion = pkgs.rsync.version;
  };

  populateScenarios = lib.concatLists (builtins.attrValues
    (import (populateTests + "/scenarios.nix") builderArgs));
  kropsScenarios = import ./scenarios.nix (builderArgs // { inherit targets; });

  # Names of the scenarios of the smoke test, besides populate's.
  smokeNames = import (populateTests + "/smoke.nix") ++ [
    "pure-lib"
    "deploy-local-buildTarget0-etcFlake0-flakefile-targetString0"
    "deploy-remote-buildTarget0-etcFlake0-flakenone-targetString1"
    "deploy-sudo-allocateTTY"
  ];

  scenarios = {
    inherit (kropsScenarios) deploy pure;
    populate = builtins.filter
      (scenario: scenario.refusals || builtins.elem scenario.name smokeNames)
      populateScenarios;
  };
  allScenarios = populateScenarios ++ lib.concatLists (builtins.attrValues kropsScenarios);

  # The stand-in for nixos-rebuild replaces it on both machines, and one for
  # nix-output-monitor, which passes its input on, prefixed, records that
  # it ran, and succeeds, is there.  writeDeploy uses it only if asked,
  # since it sets useNixOutputMonitor to false otherwise.
  module = { pkgs, ... }: {
    environment.systemPackages = [
      (pkgs.writeScriptBin "nixos-rebuild" (builtins.readFile ./nixos-rebuild.sh))
      (pkgs.writeScriptBin "nom" ''
        #! /bin/sh
        touch /tmp/nom-ran
        sed 's/^/nom: /'
      '')
    ];
    system.disableInstallerTools = true;
  };

  vm = name: scenarios: import (populateTests + "/vm.nix") {
    inherit pkgs gitHead scenarios module;
    name = "krops-${name}";
  };

  # VM tests of those of the groups of scenarios that are, or aren't,
  # exhaustive, named after the groups with prefix in front.
  testsOf = exhaustive: prefix: lib.mapAttrs
    (name: scenarios: vm (prefix + name) scenarios)
    (lib.filterAttrs (_: scenarios: scenarios != [])
      (builtins.mapAttrs
        (_: builtins.filter (scenario: scenario.exhaustive == exhaustive))
        scenarios));

  smokeScenarios = let
    selected = builtins.filter (scenario: builtins.elem scenario.name smokeNames) allScenarios;
    missing = lib.subtractLists (map (scenario: scenario.name) selected) smokeNames;
  in
    if missing != [] then
      throw "tests: smoke test names missing scenarios: ${toString missing}"
    else
      selected;

  # The scenarios whose names match the regular expression only.
  onlyScenarios = let
    selected = builtins.filter
      (scenario: builtins.match only scenario.name != null)
      allScenarios;
  in
    if only == null then
      throw "tests: -A extra.only needs --argstr only REGEX"
    else if selected == [] then
      throw "tests: no scenario's name matches ${builtins.toJSON only}"
    else
      selected;
  # The version of krops the README's example fetches, which is the
  # CHANGELOG's newest, or, with unreleased changes, at least the newest
  # released, so a release can't leave the README behind.  The README can't
  # name the release's hash, which covers the README.
  checkReadmeVersion = let
    lines = file: lib.splitString "\n" (builtins.readFile file);
    matches = regex: file: lib.concatMap
      (line: let m = builtins.match regex line; in
        if m == null then [] else m)
      (lines file);
    readme = matches ''.*rev = "refs/tags/v([0-9.]+)";.*'' ../README.md;
    headings = matches "## (.*)" ../CHANGELOG.md;
    newest = lib.findFirst (heading: heading != "Unreleased") null headings;
  in
    if builtins.length readme != 1 then
      throw "tests: README.md doesn't name one version of krops to fetch"
    else if lib.head headings == "Unreleased" then
      builtins.compareVersions (lib.head readme) newest >= 0 ||
        throw "tests: README.md fetches krops ${lib.head readme}, older than the newest release in CHANGELOG.md, ${newest}"
    else
      lib.head readme == newest ||
        throw "tests: README.md fetches krops ${lib.head readme}, but the newest release in CHANGELOG.md is ${newest}";
in

# The remote target must not count as local wherever this gets evaluated.
assert !(krops.isLocalTarget (targets.remote "/"));
assert checkReadmeVersion;

  testsOf false ""
  # Attribute sets without recurseForDerivations, so nix-build tests doesn't
  # build them: the tests built only on request, and the exhaustive ones.
  // {
    extra = {
      smoke = vm "smoke" smokeScenarios;
      only = vm "only" onlyScenarios;
    };
    exhaustive = testsOf true "exhaustive-";
  }
