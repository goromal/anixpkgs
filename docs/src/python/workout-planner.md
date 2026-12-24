# workout-planner

Weekly set-volume workout planner with Google Tasks integration.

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

## Usage

```bash
Usage: workout-planner [OPTIONS] COMMAND [ARGS]...

  Weekly set-volume workout planner with Google Tasks integration.

Options:
  --config-file PATH         Path to workout configuration YAML file.
                             [default: /homeless-shelter/configs/workout-
                             config.yaml]
  --ledger-file PATH         Path to the set ledger JSONL file.  [default:
                             /homeless-shelter/data/workout/sets.jsonl]
  --task-secrets-file PATH   Google Tasks client secrets file.  [default:
                             /homeless-
                             shelter/secrets/google/client_secrets.json]
  --task-refresh-token PATH  Google Tasks refresh token file.  [default:
                             /homeless-shelter/secrets/google/refresh.json]
  --task-list-id TEXT        UUID of the Google Task List.  [default:
                             MDY2MzkyMzI4NTQ1MTA0NDUwODY6MDow]
  --enable-logging           Enable verbose logging.
  --help                     Show this message and exit.

Commands:
  check-yesterday  Check if yesterday's workout was completed.
  generate         Log finished workouts and publish today's.
  history          Display logged sets and progress toward each group's...
```

### generate


```bash
Usage: workout-planner generate [OPTIONS]

  Log finished workouts and publish today's.

  This command: 1. Logs the sets of workout tasks checked off since the last
  run 2. Reports yesterday's progress to the tactical server 3. Picks
  exercises for the muscle groups furthest below target 4. Creates today's
  task, or refreshes the open one

  An open task that was edited or postponed keeps its contents. Nothing is
  published on rest days, after a workout today, or when no group needs work.
  On a rest day, open workouts move to the next training day.

Options:
  --dry-run                Read real tasks but don't change tasks, the ledger,
                           or tactical.
  --tactical-port INTEGER  Tactical server port to report results to.
                           [default: 60060]
  --help                   Show this message and exit.
```

### history


```bash
Usage: workout-planner history [OPTIONS]

  Display logged sets and progress toward each group's target.

Options:
  --days INTEGER  Number of days of history to display.  [default: 7]
  --help          Show this message and exit.
```

### check-yesterday


```bash
Usage: workout-planner check-yesterday [OPTIONS]

  Check if yesterday's workout was completed.

Options:
  --help  Show this message and exit.
```

