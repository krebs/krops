{ lib }: rec {

  # A source, of the one type that isn't null.  A source whose types are
  # all null, at least one of them set to null rather than left unset, has
  # the type null: evalSource leaves it out.
  source = lib.types.submodule ({ config, name, options, ... }: {
    options = {
      type = let
        known-types = lib.attrNames source-types;
        type-candidates = lib.filter (k: config.${k} != null) known-types;
        # Set to null, e.g. by optionalSource, rather than left unset, which
        # leaves them at their default's priority.
        nulled = lib.filter
          (k: options.${k}.highestPrio < (lib.mkOptionDefault null).priority)
          known-types;
      in lib.mkOption {
        default =
          if lib.length type-candidates == 1 then
            lib.head type-candidates
          else if type-candidates != [] then
            throw "populate: source ${name} has more than one type: ${lib.concatStringsSep ", " type-candidates}"
          else if nulled != [] then
            null
          else
            throw "populate: source ${name} has no type; set one of ${lib.concatStringsSep ", " known-types}, or set one to null to leave the source out";
        type = lib.types.nullOr (lib.types.enum known-types);
      };
      derivation = lib.mkOption {
        apply = x:
          if lib.types.str.check x
            then { text = x; }
            else x;
        default = null;
        type = lib.types.nullOr (lib.types.either lib.types.str source-types.derivation);
      };
      file = lib.mkOption {
        apply = x:
          if lib.types.absolute-pathname.check x || lib.types.package.check x
            then { path = x; }
            else x;
        default = null;
        type = lib.types.nullOr (lib.types.oneOf [
          lib.types.absolute-pathname
          lib.types.package
          source-types.file
        ]);
      };
      flake = lib.mkOption {
        apply = x:
          if lib.types.str.check x
            then { url = x; }
            else x;
        default = null;
        type = lib.types.nullOr (lib.types.either lib.types.str source-types.flake);
      };
      flake-input = lib.mkOption {
        default = null;
        type = lib.types.nullOr source-types.flake-input;
      };
      git = lib.mkOption {
        default = null;
        type = lib.types.nullOr source-types.git;
      };
      pass = lib.mkOption {
        default = null;
        type = lib.types.nullOr source-types.pass;
      };
      passage = lib.mkOption {
        apply = x:
          if lib.types.pathname.check x
            then { dir = x; }
            else x;
        default = null;
        type = lib.types.nullOr (lib.types.oneOf [
          lib.types.pathname
          source-types.passage
        ]);
      };
      pipe = lib.mkOption {
        apply = x:
          if lib.types.absolute-pathname.check x
            then { command = x; }
            else x;
        default = null;
        type = lib.types.nullOr (lib.types.either lib.types.absolute-pathname source-types.pipe);
      };
      symlink = lib.mkOption {
        apply = x:
          if lib.types.pathname.check x
            then { target = x; }
            else x;
        default = null;
        type = lib.types.nullOr (lib.types.either lib.types.pathname source-types.symlink);
      };
    };
  });

  # Inputs of the flake in a source that get drawn from other sources, in the
  # style of flake.nix, e.g. { nixpkgs.follows = "nixpkgs"; }.
  flake-inputs = lib.types.attrsOf (lib.types.submodule {
    options = {
      follows = lib.mkOption {
        default = null;
        type = lib.types.nullOr lib.types.str; # TODO lib.types.label
      };
      inputs = lib.mkOption {
        default = {};
        type = flake-inputs;
      };
    };
  });

  filter = lib.types.submodule {
    options = {
      type = lib.mkOption {
        type = lib.types.enum ["include" "exclude"];
        default = "exclude";
      };
      pattern = lib.mkOption {
        type = lib.types.str;
      };
    };
  };

  source-types = {
    derivation = lib.types.submodule {
      options = {
        text = lib.mkOption {
          type = lib.types.str;
        };
      };
    };
    file = lib.types.submodule {
      options = {
        inputs = lib.mkOption {
          default = {};
          type = flake-inputs;
        };
        path = lib.mkOption {
          type = lib.types.absolute-pathname;
        };
        rewriteLock = lib.mkOption {
          default = true;
          type = lib.types.bool;
        };
        useChecksum = lib.mkOption {
          default = false;
          type = lib.types.bool;
        };
        # What the run record tells about what got delivered, besides
        # whether it changed, see populate's README.
        record = lib.mkOption {
          default = null;
          type = lib.types.nullOr (lib.types.submodule {
            options = {
              commit = lib.mkOption {
                default = false;
                type = lib.types.bool;
              };
              digest = lib.mkOption {
                default = false;
                type = lib.types.bool;
              };
            };
          });
        };
        exclude = lib.mkOption {
          apply = x:
            if x != [] then
              lib.warn
                "file.*.exclude is deprecated in favor of file.*.filters"
                x
            else
              x;
          description = ''
            DEPRECATED, use `filters`.
          '';
          type = lib.types.listOf lib.types.str;
          default = [];
          example = [".git"];
        };
        filters = lib.mkOption {
          type = lib.types.listOf filter;
          default = [];
          example = [
            {
              type = "include";
              pattern = "*.nix";
            }
            {
              type = "include";
              pattern = "*/";
            }
            {
              type = "exclude";
              pattern = "*";
            }
          ];
        };
        deleteExcluded = lib.mkOption {
          default = true;
          type = lib.types.bool;
        };
        insecureLinks = lib.mkOption {
          default = null;
          type = lib.types.nullOr lib.types.bool;
        };
      };
    };
    flake = lib.types.submodule {
      options = {
        fetchOnTarget = lib.mkOption {
          default = false;
          type = lib.types.bool;
        };
        url = lib.mkOption {
          type = lib.types.str; # TODO lib.types.flake-ref
        };
        inputs = lib.mkOption {
          default = {};
          type = flake-inputs;
        };
        materialize = lib.mkOption {
          default = false;
          type = lib.types.bool;
        };
        patches = lib.mkOption {
          apply = map toString;
          default = [];
          type = lib.types.listOf lib.types.path;
        };
        rewriteLock = lib.mkOption {
          default = true;
          type = lib.types.bool;
        };
      };
    };
    flake-input = lib.types.submodule {
      options = {
        fetchOnTarget = lib.mkOption {
          default = false;
          type = lib.types.bool;
        };
        url = lib.mkOption {
          type = lib.types.str; # TODO lib.types.flake-ref
        };
        inputs = lib.mkOption {
          default = {};
          type = flake-inputs;
        };
        materialize = lib.mkOption {
          default = false;
          type = lib.types.bool;
        };
        patches = lib.mkOption {
          apply = map toString;
          default = [];
          type = lib.types.listOf lib.types.path;
        };
        rewriteLock = lib.mkOption {
          default = true;
          type = lib.types.bool;
        };
        name = lib.mkOption {
          type = lib.types.str;
        };
        requireInputs = lib.mkOption {
          default = true;
          type = lib.types.bool;
        };
      };
    };
    git = lib.types.submodule {
      options = {
        clean = {
          exclude = lib.mkOption {
            default = [];
            type = lib.types.listOf lib.types.str;
          };
        };
        fetchAlways = lib.mkOption {
          type = lib.types.bool;
          default = false;
        };
        inputs = lib.mkOption {
          default = {};
          type = flake-inputs;
        };
        ref = lib.mkOption {
          type = lib.types.str; # TODO lib.types.git.ref
        };
        reclone = lib.mkOption {
          default = false;
          type = lib.types.bool;
        };
        rewriteLock = lib.mkOption {
          default = true;
          type = lib.types.bool;
        };
        url = lib.mkOption {
          type = lib.types.str; # TODO lib.types.git.url
        };
        shallow = lib.mkOption {
          default = false;
          type = lib.types.bool;
        };
      };
    };
    pass = lib.types.submodule {
      options = {
        dir = lib.mkOption {
          type = lib.types.absolute-pathname;
        };
        name = lib.mkOption {
          type = lib.types.pathname; # TODO relative-pathname
        };
      };
    };
    passage = lib.types.submodule {
      options = {
        age = lib.mkOption {
          default = "age";
          type = lib.types.pathname;
        };
        dir = lib.mkOption {
          type = lib.types.pathname;
        };
        # Populate defaults to ~/.passage/identities when it runs, which
        # evaluation can't tell in pure mode.
        identities_file = lib.mkOption {
          default = null;
          type = lib.types.nullOr lib.types.pathname;
        };
      };
    };
    pipe = lib.types.submodule {
      options = {
        command = lib.mkOption {
          type = lib.types.absolute-pathname;
        };
      };
    };
    symlink = lib.types.submodule {
      options = {
        inputs = lib.mkOption {
          default = {};
          type = flake-inputs;
        };
        target = lib.mkOption {
          type = lib.types.pathname; # TODO relative-pathname
        };
      };
    };
  };

}
