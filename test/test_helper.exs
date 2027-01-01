alias Obscura.Eval.ModelSuites

env = System.get_env()
# Dependency compilation must not determine which levels the test suite can capture.
Logger.configure(level: :debug)
ExUnit.start(exclude: ModelSuites.exclusions(env))

ModelSuites.check_selected!(ExUnit.configuration()[:include], env)

Code.require_file("support/soak_report_fixture.exs", __DIR__)
Code.require_file("support/diagnostic_report_fixture.exs", __DIR__)
Code.require_file("support/gliner_parity_assertions.exs", __DIR__)
Code.require_file("support/telemetry_handler.exs", __DIR__)
