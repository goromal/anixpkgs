{
  buildPythonPackage,
  setuptools,
  pytestCheckHook,
  click,
  pyyaml,
  easy-google-auth,
  aapis-py,
  grpcio,
  pkg-src,
}:
buildPythonPackage rec {
  pname = "workout-planner";
  version = "0.0.1";
  pyproject = true;
  build-system = [ setuptools ];
  src = pkg-src;
  propagatedBuildInputs = [
    click
    pyyaml
    easy-google-auth
    aapis-py
    grpcio
  ];
  nativeCheckInputs = [ pytestCheckHook ];
  meta = {
    description = "Weekly set-volume workout planner with Google Tasks integration.";
    longDescription = ''
      Tracks challenging sets per muscle group over the last 7 days and publishes
      workouts for the groups furthest below target as Google Tasks. Workouts are
      picked by fixed rules, without an LLM.

      [Repository](https://github.com/goromal/workout-planner)

      ### Data Flow

      ```
      05:30 ats-workout-planner
          ├─ authm refresh (Google Auth)
          ├─ rcrsync sync configs (Sync config file)
          └─ workout-planner generate
              ├─ Log checked-off workout tasks to ~/data/workout/sets.jsonl
              ├─ Report yesterday's progress to the tactical server
              ├─ Rest day → move open workouts to the next training day → Exit
              ├─ Already trained today, or workout postponed → Exit
              ├─ Pick exercises for the groups furthest below target
              └─ Create a "P0: Workout: ..." task, or refresh the open one

      06:00 ats-task-migrator
          └─ Migrates incomplete tasks
      ```

      ### Logging

      Checking a task off credits every set in it. Edit a line first if you did
      fewer sets or used another weight. Filling in `last-set reps` lets the
      weight go up.

      ### Configuration

      **(Default) Location**: `~/configs/workout-config.yaml`

      ```yaml
      preferences:
        frequency_per_week: 4 # only used to score "Planned workout"
        rest_days:
          - sunday
      volume: # optional overrides
        targets:
          back: 10
      ```

      Default targets and exercises are listed in
      [default_volume.yaml](https://github.com/goromal/workout-planner/blob/master/workout_planner/default_volume.yaml).
    '';
    autoGenUsageCmd = "--help";
    subCmds = [
      "generate"
      "history"
      "check-yesterday"
    ];
  };
}
