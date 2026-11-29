import Agentic
import AgenticRuntime
import Arguments

public extension Agentic {
    enum CommandLine<
        Application: AgenticApplicationProviding
    >:
        ArgumentCommand
    {
        public static var name: String {
            "agentic"
        }

        public static var defaultChild: Help.Type {
            Help.self
        }

        public static var children: [ArgumentCommandType] {
            [
                Help.self,
                AgenticDiagnosticsCommand<Application>.self,
                AgenticToolCommand<Application>.self,
                AgenticRunShellCommand<Application>.self,
                AgenticLogCommand<Application>.self,
                AgenticIntentsCommand<Application>.self,
                AgenticLoaCommand<Application>.self,
                AgenticHostCommand<Application>.self,
                AgenticFrameModuleCommand<Application>.self,
                AgenticSettingsModernizeCommand<Application>.self,
                AgenticExampleCommand<Application>.self,
            ]
        }

        public static func main() async {
            await ArgumentProgram.main(
                command: Self.self,
                errorHandler: { error in
                    AgenticCommandLineIO.writeError(
                        error,
                        commandName: name
                    )

                    return 1
                }
            )
        }

        public enum Help:
            RunnableArgumentCommand
        {
            public static var name: String {
                "help"
            }

            public static func run(
                _ invocation: ParsedInvocation
            ) async throws {
                _ = invocation

                print(
                    ArgumentHelpRenderer().render(
                        command: try CommandLine<Application>.spec()
                    )
                )
            }
        }
    }
}
