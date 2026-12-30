# Smooth Players on a Bad Connection

Project files for tutorial 04 of the Godot Co-op series by Phaix on YouTube (https://www.youtube.com/@Phaix).

Smooth co-op multiplayer in Godot 4 on a bad connection: a UDP lag that delays and drops packets, entity interpolation of the other players, a host that moves every body from the inputs, and client-side prediction with reconciliation.

## Steps

Every step of the video is its own folder in `steps/`, the exact state at the end of that
part. Open the project in Godot 4.7, then open `steps/<step>/main.tscn` and press F6 to run
that step. The project's main scene is the final step.

| Folder | Part of the video |
|---|---|
| `steps/step_00_start` | Starting point (the final state of the previous tutorial) |
| `steps/step_01_a_bad_connection_on_purpose` | Step 1 - A bad connection on purpose |
| `steps/step_02_the_others_from_the_past` | Step 2 - The others from the past |
| `steps/step_03_the_host_moves_every_body` | Step 3 - The host moves every body |
| `steps/step_04_your_own_walk_at_once` | Step 4 - Your own walk at once |

## Controls

- To play with several windows: Debug, Customize Run Instances, Enable Multiple Instances, set the count (2 to 7), OK, then press F5.
- Type a name, then press Host in one window and Join in the others. The address field holds the host's IP address, and 127.0.0.1 is this computer.
- Tick Bad connection before Join, and that client plays through a lag: every packet waits 0.15 s each way, up to 0.1 s more, and one in 20 is lost. The numbers are exported in lag.gd.
- In the lobby, a joined game presses Ready. Start is in the host's window only. It stays grey until every game is ready.
- W A S D or the arrow keys walk, and so does the left stick of a gamepad.
- Click into the window to capture the mouse, then the mouse or the right stick looks around. Esc frees the mouse.
- The lag comes in `step_01_a_bad_connection_on_purpose`, the others from the past in `step_02_the_others_from_the_past`, the host's authority in `step_03_the_host_moves_every_body`, and prediction in `step_04_your_own_walk_at_once`.

## Tests

```sh
godot --headless --path . -s res://tests/run_tests.gd
```

## Changed since the video

- `player.gd` has two new lines in `_on_synchronized()`, from step 2 on: a fast host draws two frames in one physics tick and sends that tick twice, and after a short stall the other player could vanish for a frame. The second copy is skipped now.
- The code on screen in the video is the version without these two lines.

## Support

Support the channel: https://ko-fi.com/phaix or https://github.com/sponsors/schemann

## License

Code and scenes: MIT (see LICENSE).
The figure and its skins: Animated Characters Protagonists 1.2 by Kenney (www.kenney.nl, https://kenney.nl/assets/animated-characters-protagonists), CC0, see character/License.txt.
The scrap in the look ahead at the next tutorial (tools/preview, used by the takes only): Pirate Kit by Kenney (www.kenney.nl, https://kenney.nl/assets/pirate-kit), CC0, see tools/preview/pirate-kit/License.txt.
