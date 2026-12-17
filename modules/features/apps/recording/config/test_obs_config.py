import importlib.util
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("obs_config", Path(__file__).with_name("obs_config.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

# The generated spec, passed by the check; a small default keeps the tests runnable alone.
SPEC = json.loads(Path(os.environ["OBS_SPEC"]).read_text()) if "OBS_SPEC" in os.environ else None

BASIC = """[General]
Name=Untitled

[Output]
Mode=Simple

[AdvOut]
RecTracks=1
RecEncoder=none

[Audio]
SampleRate=48000
"""


def collection():
    mic = {
        "name": "Mic/Aux",
        "uuid": "mic-uuid",
        "id": "pulse_input_capture",
        "versioned_id": "pulse_input_capture",
        "mixers": 199,
        "volume": 0.5,
        "settings": {"device_id": "old-mic"},
        "filters": [{"name": "Gain", "id": "gain_filter", "settings": {"db": 8.0}}],
    }
    desktop = {
        "name": "Desktop Audio",
        "uuid": "desktop-uuid",
        "id": "pulse_output_capture",
        "versioned_id": "pulse_output_capture",
        "mixers": 195,
        "settings": {"device_id": "default"},
    }
    scene = {
        "name": "Scene",
        "uuid": "scene-uuid",
        "id": "scene",
        "settings": {"id_counter": 7, "items": [{"name": "Screen", "source_uuid": "screen-uuid", "id": 7}]},
    }
    screen = {"name": "Screen", "uuid": "screen-uuid", "id": "pipewire-screen-capture-source", "settings": {}}
    return {
        "AuxAudioDevice1": mic,
        "DesktopAudioDevice1": desktop,
        "current_scene": "Scene",
        "scaling_level": -15,
        "sources": [screen, scene],
    }


class ObsConfigTests(unittest.TestCase):
    def setUp(self):
        self.assertIsNotNone(SPEC, "OBS_SPEC must point at the generated spec")
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.spec = self.root / "spec.json"
        self.spec.write_text(json.dumps(SPEC))
        self.config = self.root / "obs-studio"
        self.profile = self.config / "basic/profiles/Untitled"
        self.profile.mkdir(parents=True)
        (self.profile / "basic.ini").write_text(BASIC)
        self.scenes = self.config / "basic/scenes/Untitled.json"
        self.scenes.parent.mkdir(parents=True)
        self.scenes.write_text(json.dumps(collection()))
        websocket = self.config / "plugin_config/obs-websocket/config.json"
        websocket.parent.mkdir(parents=True)
        websocket.write_text(json.dumps({"server_enabled": False, "server_password": "secret", "server_port": 4455}))

    def run_mode(self, mode, running=False):
        with patch("sys.stdout"), patch("sys.stderr"):
            return module.main([str(self.spec), str(self.config), mode], running=lambda: running)

    def scene_file(self):
        return json.loads(self.scenes.read_text())

    def test_check_reports_drift_and_apply_converges(self):
        self.assertEqual(self.run_mode("check"), 1)
        self.assertEqual(self.run_mode("apply"), 0)
        self.assertEqual(self.run_mode("check"), 0)
        before = {path: path.read_bytes() for path in self.config.rglob("*") if path.is_file()}
        self.assertEqual(self.run_mode("apply"), 0)
        after = {path: path.read_bytes() for path in self.config.rglob("*") if path.is_file()}
        self.assertEqual(before, after, "a second apply must change nothing")

    def test_apply_sets_recording_output(self):
        self.run_mode("apply")
        basic = (self.profile / "basic.ini").read_text()
        self.assertIn("[Output]\nMode=Advanced\n", basic)
        self.assertIn("RecTracks=31\n", basic)
        self.assertIn("RecEncoder=obs_nvenc_hevc_tex\n", basic)
        self.assertIn("RecFormat2=hybrid_mp4\n", basic)
        self.assertIn("[Audio]\nSampleRate=48000\n", basic)
        encoder = json.loads((self.profile / "recordEncoder.json").read_text())
        self.assertEqual(
            (encoder["rate_control"], encoder["cqp"], encoder["keyint_sec"], encoder["profile"]), ("CQP", 18, 2, "main")
        )
        self.assertIn("[Video]\nColorFormat=NV12\n", basic)

    def test_each_track_holds_one_source_and_track_one_holds_all(self):
        self.run_mode("apply")
        data = self.scene_file()
        sources = {s["name"]: s for s in data["sources"]}
        stems = {
            "Mic/Aux": data["AuxAudioDevice1"]["mixers"],
            "Discord": data["DesktopAudioDevice1"]["mixers"],
            "Jogo": sources["Jogo"]["mixers"],
            "Mic (cru)": data["AuxAudioDevice2"]["mixers"],
        }
        for track in range(2, 6):
            self.assertEqual(sum(1 for mask in stems.values() if mask & (1 << (track - 1))), 1, f"track {track}")
        self.assertEqual({name for name, mask in stems.items() if mask & 1}, {"Mic/Aux", "Discord", "Jogo"})

    def test_apply_keeps_ui_state(self):
        self.run_mode("apply")
        data = self.scene_file()
        mic = data["AuxAudioDevice1"]
        self.assertEqual(mic["uuid"], "mic-uuid")
        self.assertEqual(mic["volume"], 0.5)
        self.assertEqual(mic["filters"][0]["name"], "Gain")
        self.assertEqual(data["DesktopAudioDevice1"]["uuid"], "desktop-uuid")
        self.assertEqual(data["scaling_level"], -15)
        websocket = json.loads((self.config / "plugin_config/obs-websocket/config.json").read_text())
        self.assertEqual((websocket["server_enabled"], websocket["server_password"]), (True, "secret"))

    def test_game_capture_joins_the_scene_once(self):
        self.run_mode("apply")
        self.run_mode("apply")
        data = self.scene_file()
        game = next(s for s in data["sources"] if s["name"] == "Jogo")
        scene = next(s for s in data["sources"] if s["name"] == "Scene")
        items = [item for item in scene["settings"]["items"] if item["source_uuid"] == game["uuid"]]
        self.assertEqual(len(items), 1)
        self.assertEqual(items[0]["id"], 8)
        self.assertEqual(scene["settings"]["id_counter"], 8)

    def test_apply_leaves_files_alone_while_obs_runs(self):
        original = self.scenes.read_text()
        self.assertEqual(self.run_mode("apply", running=True), 0)
        self.assertEqual(self.scenes.read_text(), original)
        self.assertEqual(self.run_mode("check"), 1)

    def test_unreadable_configuration_never_fails_apply(self):
        websocket = self.config / "plugin_config/obs-websocket/config.json"
        websocket.write_text("")
        self.assertEqual(self.run_mode("apply"), 0)
        self.assertEqual(self.run_mode("check"), 1)
        self.assertEqual(websocket.read_text(), "")

    def test_apply_keeps_file_modes(self):
        websocket = self.config / "plugin_config/obs-websocket/config.json"
        websocket.chmod(0o600)
        self.run_mode("apply")
        self.assertEqual(websocket.stat().st_mode & 0o777, 0o600)

    def test_detects_obs_by_its_wrapped_process_name(self):
        proc = self.root / "proc"
        (proc / "1").mkdir(parents=True)
        (proc / "1/comm").write_text("zsh\n")
        self.assertFalse(module.obs_running(proc))
        (proc / "2").mkdir()
        (proc / "2/comm").write_text(".obs-wrapped\n")
        self.assertTrue(module.obs_running(proc))

    def test_missing_configuration_never_fails_apply(self):
        self.scenes.unlink()
        self.assertEqual(self.run_mode("apply"), 0)
        self.assertEqual(self.run_mode("check"), 1)
        self.assertFalse(self.scenes.exists())


if __name__ == "__main__":
    unittest.main(argv=sys.argv[:1])
