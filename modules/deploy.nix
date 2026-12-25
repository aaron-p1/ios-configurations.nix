{
  lib,
  pkgs,
  config,
  ...
}:
let
  inherit (lib)
    concatStringsSep
    concatMap
    isList
    escapeShellArg
    mkOption
    types
    optionals
    optionalString
    ;

  escapeSomeShellArgs =
    args:
    concatStringsSep " " (
      concatMap (
        arg:
        if arg ? noEscape then
          if isList arg.value then arg.value else [ arg.value ]
        else
          [
            (escapeShellArg arg)
          ]
      ) args
    );

  defaultProfileDeployCmdList = [
    "${pkgs.go-ios}/bin/ios"
    "profile"
    "add"
    config.profiles.mobileconfig
  ]
  ++ (optionals (config.target.udid != null) [
    "--udid"
    config.target.udid
  ])
  ++ [
    {
      noEscape = true;
      value = [
        # in the script only one can ever be set. *_PROG takes precedence
        "\${IOS_DEPLOY_KEY_PROG:+--p12file <($IOS_DEPLOY_KEY_PROG)}"
        ''''${IOS_DEPLOY_KEY:+--p12file "$IOS_DEPLOY_KEY"}''
      ];
    }
  ];

  defaultProfileDeployCmd = ''
    ${escapeSomeShellArgs defaultProfileDeployCmdList} \
      2>&1 | ${pkgs.jq}/bin/jq -Rr --unbuffered '. as $line | try fromjson catch $line'
  '';
in
{
  _class = "ios";

  options.deploy = {
    script = mkOption {
      type = types.package;
      readOnly = true;
      description = "The script that deploys the config to a device.";
    };

    profileDeployCmd = mkOption {
      type = types.lines;
      default = defaultProfileDeployCmd;
      description = ''
        The commands to deploy the profile to a device.
        This is used by the deploy script.

        Env vars IOS_DEPLOY_KEY_PROG and IOS_DEPLOY_KEY can be used to provide
        a p12 file for supervised deployment.

        Priority:
        1. IOS_DEPLOY_KEY_PROG: a command that outputs p12 content
        2. IOS_DEPLOY_KEY: a path to a p12 file

        If neither env var was provided, the deploy script will call the cmd
        without the option `--p12file`.

        For decryption of p12 files, the env var P12_PASSWORD can be set or
        the script will prompt for a password if IOS_DEPLOY_KEY was used.
        IOS_DEPLOY_KEY_PROG output is assumed to be unencrypted.

        default: `ios profile add <profile> [--udid <udid>] [--p12file <key from env>]`
      '';
      defaultText = lib.literalExpression ''
        '''
        ''${pkgs.go-ios}/bin/ios profile add ''${config.profiles.mobileconfig} \
          ''${optionalString (config.target.udid != null) "--udid ''${config.target.udid}"} \
          '''''${IOS_DEPLOY_KEY_PROG:+--p12file <($IOS_DEPLOY_KEY_PROG)} \
          '''''${IOS_DEPLOY_KEY:+--p12file "$IOS_DEPLOY_KEY"} \
          2>&1 | ''${jq}/bin/jq -Rr --unbuffered '. as $line | try fromjson catch $line'
        '''
      '';
    };
  };

  config.deploy.script =
    (pkgs.writeShellScriptBin "deploy-ios-config" ''
      set -euo pipefail

      ${optionalString config.profiles.enable
        # bash
        ''
          set +e
          (
            set -e
            echo "Deploying profiles..."
            [[ ''${IOS_DEPLOY_KEY_PROG:-} ]] && IOS_DEPLOY_KEY=

            if [[ ''${IOS_DEPLOY_KEY:-} && ! -v P12_PASSWORD ]]; then
              IFS= read -rsp 'P12 password: ' P12_PASSWORD || exit 1
              echo >&2
              export P12_PASSWORD
            fi

            ${config.deploy.profileDeployCmd}
            echo -e "\n\e[32mSuccessfully deployed profile\e[0m"
          )
          rc=$?
          set -e

          if [ $rc -ne 0 ]; then
            echo -e "\n\e[31mFailed to deploy profile (exit code $rc)\e[0m"
            exit $rc
          fi
        ''
      }
    '').overrideAttrs
      (old: {
        passthru = (old.passthru or { }) // {
          inherit config;
        };
      });
}
