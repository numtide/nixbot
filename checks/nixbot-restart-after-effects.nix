# services.nixbot.restartAfterEffects: a deploy effect that switches the
# host of nixbot must see its own end. The effect here stands in for that
# deploy: it runs until the test script opens a port, which it does after
# the switch.
let
  gatePort = 7777;
  flakeText = pkgs: ''
    {
      outputs = { self }: {
        checks.${pkgs.stdenv.hostPlatform.system}.test = derivation {
          name = "test";
          system = "${pkgs.stdenv.hostPlatform.system}";
          builder = "/bin/sh";
          args = [ "-c" "echo hello > $out" ];
        };
        herculesCI.onPush.default.outputs.effects.deploy = derivation {
          name = "deploy";
          system = "${pkgs.stdenv.hostPlatform.system}";
          # The effect sandbox uses `nix develop`, which requires bash as
          # the builder and an `outputs` env var for its env dump.
          builder = "${pkgs.runtimeShell}";
          args = [
            "-c"
            "until (: < /dev/tcp/127.0.0.1/${toString gatePort}) 2>/dev/null; do ${pkgs.coreutils}/bin/sleep 1; done"
          ];
          outputs = [ "out" ];
          isEffect = true;
        };
      };
    }
  '';
in
(import ./lib.nix) {
  name = "nixbot-restart-after-effects";
  nodes.machine =
    { pkgs, ... }:
    {
      imports = [ (import ./github-node.nix { inherit flakeText; }) ];

      # The raw test effect references bash and coreutils without
      # declaring them as derivation inputs, so they are only visible to
      # the builder without the nix build sandbox.
      nix.settings.sandbox = false;

      services.nixbot.restartAfterEffects = true;

      environment.systemPackages = [ pkgs.python3 ];

      specialisation.changed.configuration = {
        systemd.services.nixbot.environment.GENERATION = "two";
      };
    };

  testScript = ''
    ${builtins.readFile ./github-helpers.py}

    machine.start()
    machine.wait_for_unit("nixbot.service")
    machine.wait_until_succeeds(
        "curl --fail -s http://127.0.0.1:8010/health", timeout=120
    )
    system = machine.succeed("readlink -f /run/current-system").strip()


    def pid():
        return machine.succeed(
            "systemctl show -p MainPID --value nixbot.service"
        ).strip()


    def wait_for_restart(old):
        machine.wait_until_succeeds(
            "pid=$(systemctl show -p MainPID --value nixbot.service); "
            f'test "$pid" != 0 && test "$pid" != {old}',
            timeout=120,
        )
        machine.wait_for_unit("nixbot.service")


    def generation_two():
        return machine.execute(
            f"tr '\\0' '\\n' < /proc/{pid()}/environ | grep -x GENERATION=two"
        )[0] == 0


    def deploy_conclusions():
        return [
            conclusion
            for name, conclusion in completed_check_runs(machine).items()
            if "default.deploy" in name
        ]


    with subtest("with no effect, the switch is good and nixbot restarts at once"):
        first = pid()
        # fails when it finds nixbot between its exit and its start as a failed unit
        machine.succeed(
            f"{system}/specialisation/changed/bin/switch-to-configuration test >&2"
        )
        wait_for_restart(first)
        assert generation_two()

    with subtest("the switch does not restart nixbot while an effect runs"):
        push_webhook(machine)
        # the sandbox of the effect, not that of the evaluation
        machine.wait_until_succeeds(
            "pgrep -f -- '--hostname hercules-c[i]'", timeout=600
        )
        second = pid()
        machine.succeed(f"{system}/bin/switch-to-configuration test >&2")
        machine.sleep(10)
        assert pid() == second
        machine.succeed("pgrep -f -- '--hostname hercules-c[i]'")
        assert not deploy_conclusions()

    with subtest("the effect ends as a success"):
        machine.succeed(
            "systemd-run --unit=gate python3 -m http.server "
            "--bind 127.0.0.1 ${toString gatePort}"
        )
        retry(lambda _: deploy_conclusions() == ["success"], timeout_seconds=120)

    with subtest("nixbot then restarts with its new unit"):
        wait_for_restart(second)
        assert not generation_two()
        machine.fail("journalctl -u nixbot.service | grep 'Failed with result'")

    with subtest("recovery does not record the effect as interrupted"):
        # recovery runs after the unit is up
        machine.sleep(15)
        assert deploy_conclusions() == ["success"]
  '';
}
