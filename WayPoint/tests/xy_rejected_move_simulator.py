"""Simulator-only regression harness: expire ownership on the first move."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "movement" / "virtualstage" / "worker"))
import stage_worker


class RejectFirstMove(stage_worker.Engine):
    def command(self, envelope):
        if not self.config.get("simulate"):
            raise RuntimeError("This test harness only supports simulator mode")
        if envelope.get("CommandType") in stage_worker.MOVES and not getattr(self, "injected", False):
            self.injected = True
            self.owner = None
        return super().command(envelope)


# This assignment also runs in the spawned hardware simulator child.
stage_worker.Engine = RejectFirstMove

if __name__ == "__main__":
    stage_worker.main()
