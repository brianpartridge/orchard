import Foundation

/// The environment of a worker. It has nothing else of Brian's environment.
struct WorkerEnvironment {
  var values: [String: String]

  init(request: WorkerRequest, folder: PearFolder, token: String, current: [String: String]) {
    values = [
      "HOME": folder.home.path,
      "LANG": current["LANG"] ?? "en_US.UTF-8",
      "GH_TOKEN": token,
      "GH_CONFIG_DIR": folder.gitHubConfig.path,
      "GIT_CONFIG_GLOBAL": folder.gitConfig.path,
      // The system config has the keychain helper, which knows Brian's login.
      "GIT_CONFIG_NOSYSTEM": "1",
      "PEAR_ROLE": request.role.rawValue,
      "PEAR_WORKER": request.worker,
      // The worker's sandbox is on, and macOS does not allow a second one inside it.
      "PEAR_OUTER_SANDBOX": "1",
      // mise does not run in a folder that nobody trusted, such as a new worktree.
      "MISE_TRUSTED_CONFIG_PATHS": folder.worktrees.path,
    ]
    for name in ["USER", "PATH", "TMPDIR"] { values[name] = current[name] }
  }
}
