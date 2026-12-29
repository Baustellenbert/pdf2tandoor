"""Tests für die Texterkennung mit nachgebauten Bibliotheken, damit beide Wege auf jedem System geprüft sind."""
import sys
import unittest
from pathlib import Path
from types import SimpleNamespace as N
from unittest import mock

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import vorlagen  # noqa: E402

BILD = Image.new("RGB", (200, 100), "white")


class Texterkennung(unittest.TestCase):
    def test_macos(self):
        treffer = [N(topCandidates_=lambda _, t=t: [N(string=lambda: t)], boundingBox=lambda: N(origin=N(x=0.1, y=0.2), size=N(width=0.5, height=0.1)))
                   for t in ("• 3 EL Olivenol", " ")]
        anfrage = mock.Mock(**{"results.return_value": treffer})
        steuerung = mock.Mock(**{"performRequests_error_.return_value": (True, None)})
        vision = mock.MagicMock()
        vision.VNRecognizeTextRequest.alloc().init.return_value = anfrage
        vision.VNImageRequestHandler.alloc().initWithData_options_.return_value = steuerung
        with mock.patch.dict(sys.modules, {"Vision": vision, "Foundation": mock.MagicMock()}), mock.patch.object(sys, "platform", "darwin"):
            (links, unten, rechts, oben, text), = vorlagen.recognize(BILD)
        self.assertEqual(text, "3 EL Olivenöl")
        self.assertEqual([round(x, 2) for x in (links, unten, rechts, oben)], [0.1, 0.2, 0.6, 0.3])

    def test_andere_systeme(self):
        fund = N(boxes=[[(20, 10), (120, 10), (120, 30), (20, 30)]], txts=["1 I Milch"])
        with mock.patch.object(vorlagen, "_RAPID", [lambda _: fund]), mock.patch.dict(sys.modules, {"numpy": mock.MagicMock()}), \
                mock.patch.object(sys, "platform", "linux"):
            (links, unten, rechts, oben, text), = vorlagen.recognize(BILD)
        self.assertEqual(text, "1 l Milch")        # y wächst nach oben
        self.assertEqual([round(x, 2) for x in (links, unten, rechts, oben)], [0.1, 0.7, 0.6, 0.9])

    def test_nichts_gefunden(self):
        with mock.patch.object(vorlagen, "_RAPID", [lambda _: N(boxes=None, txts=None)]), mock.patch.dict(sys.modules, {"numpy": mock.MagicMock()}), \
                mock.patch.object(sys, "platform", "linux"):
            self.assertEqual(vorlagen.recognize(BILD), [])


if __name__ == "__main__":
    unittest.main()
