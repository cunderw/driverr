import Foundation
import Testing

@testable import DriverrTranscript

/// The one derivation the whole tier-2 path stands on.
struct ClaudeProjectsTests {
  @Test("every slash becomes a dash")
  func slashes() {
    #expect(
      ClaudeProjects.slug(forWorkingDirectory: "/Users/x/Dev/projects/app")
        == "-Users-x-Dev-projects-app"
    )
  }

  @Test("a worktree path keeps its own shape")
  func worktrees() {
    #expect(
      ClaudeProjects.slug(
        forWorkingDirectory: "/Users/x/Dev/projects/app-worktrees/feat-1-example"
      ) == "-Users-x-Dev-projects-app-worktrees-feat-1-example"
    )
  }

  /// No real working directory here had a dot, so this was established with a throwaway
  /// session: `…/dot.test.dir` wrote `…-dot-test-dir`.
  @Test("every dot becomes a dash too, including in a worktree name")
  func dots() {
    #expect(ClaudeProjects.slug(forWorkingDirectory: "/tmp/dot.test.dir") == "-tmp-dot-test-dir")
    #expect(
      ClaudeProjects.slug(forWorkingDirectory: "/Users/x/Dev/my.app/worktrees/fix-1.2.3")
        == "-Users-x-Dev-my-app-worktrees-fix-1-2-3"
    )
    #expect(ClaudeProjects.slug(forWorkingDirectory: "/Users/x/.claude") == "-Users-x--claude")
  }

  @Test("a trailing slash names the same directory as no trailing slash")
  func trailingSlash() {
    #expect(
      ClaudeProjects.slug(forWorkingDirectory: "/Users/x/dev/")
        == ClaudeProjects.slug(forWorkingDirectory: "/Users/x/dev")
    )
    #expect(ClaudeProjects.slug(forWorkingDirectory: "/") == "-")
  }

  /// Established with a throwaway session: `…\sp ace_x+y` wrote `…-sp-ace-x-y`.
  @Test("every other character that is not an ASCII letter or digit becomes a dash")
  func otherCharacters() {
    #expect(ClaudeProjects.slug(forWorkingDirectory: "/Users/x/sp ace_x+y") == "-Users-x-sp-ace-x-y")
  }

  @Test("a Windows path loses its drive colon and backslashes")
  func windowsPaths() {
    #expect(ClaudeProjects.slug(forWorkingDirectory: #"C:\Users\me"#) == "C--Users-me")
    #expect(ClaudeProjects.slug(forWorkingDirectory: #"C:\Users\me\code\my.app"#) == "C--Users-me-code-my-app")
  }

  /// Not expanded on purpose. A relative or tilde `cwd` derives a directory that does not
  /// exist, which is the true answer; expanding `~` would guess the host's home.
  @Test("a relative or tilde path is not expanded")
  func relativePathsAreNotExpanded() {
    #expect(ClaudeProjects.slug(forWorkingDirectory: "~/dev/driverr") == "--dev-driverr")
    #expect(ClaudeProjects.slug(forWorkingDirectory: "dev/driverr") == "dev-driverr")
  }
}
