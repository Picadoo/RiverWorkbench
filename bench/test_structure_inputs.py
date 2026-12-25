"""Exercise text to workfile conversion without downloading example projects."""
from pathlib import Path
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent / "dropin_suite"))
import ras_plan_stager as st


class StructureInputs(unittest.TestCase):
    def test_barrels_are_not_inlet_scale(self):
        lines = ["LW Culv=2,3,5,12,.013,.4,1,8,1,11,10,2,C1,0,9",
                 "      20      21      24      25", "LW Culv Bottom n=.022"]
        group, end = st._culvert_record(lines, 0)
        self.assertEqual(end, 3)
        self.assertEqual(group["n_barrels"], 2)
        self.assertEqual(group["barrel_stas"], [(20, 21), (24, 25)])
        self.assertEqual(group["bot_n"], .022)
        self.assertEqual(group["scale"], 1)
        self.assertEqual(st._culvert_lines([group])[-1], lines[1])
        with self.assertRaises(ValueError):
            st._culvert_record(lines[:1], 0)

    def test_gate_centers_and_flap_direction(self):
        lines = ["Type RM Length L Ch R = 6 ,2,,,", "Lateral Weir Flap Gates= 2",
                 "LW Gate Name Wd,H,Inv,GCoef", "G,7,4,5,.62,0,1,.5,0,3,0,,,2,0,.8",
                 "      15      25"]
        _, s = st._parse_structure(lines, 0, 6, "A", "B", "2")
        self.assertEqual(s["gates"][0]["centers"], [15, 25])
        self.assertEqual(st._culvert_header(s).split(), ["0", "T", "F"])
        self.assertEqual(st._gate_lines(s["gates"])[0][16:32].split(), ["4", "7"])
        with self.assertRaises(ValueError):
            st._parse_structure(lines[:-1], 0, 6, "A", "B", "2")

    def test_stale_breach_does_not_block_a_different_geometry(self):
        with tempfile.TemporaryDirectory() as folder:
            plan = Path(folder) / "sample.p01"
            geom = Path(folder) / "sample.g01"
            geom.write_text("River Reach=A,B\nType RM Length L Ch R = 5 ,123,,, \n"
                            "Connection=North Dam,12,34\n", encoding="ascii")
            stale = "Breach Loc=A,C,123,True\nBreach Loc=,,,True,Dam\n"
            plan.write_text(stale + "Breach Loc=A,B,123,False\n", encoding="ascii")
            st._check_breach_targets(plan, geom)
            for record in ["a,b,123.0,True", ",,,True,North Dam", "A,B,123,-1", "A,B,123,?"]:
                with self.subTest(record=record):
                    plan.write_text(stale + f"Breach Loc={record}\n", encoding="ascii")
                    with self.assertRaisesRegex(ValueError, "溃口"):
                        st._check_breach_targets(plan, geom)

    def test_bridge_and_pier_intersection(self):
        xs = {"sta_elev": [(0, 10), (5, 0), (10, 10)]}
        bridge = {"rs": "2", "US_lid": [(0, 6), (10, 6)], "piers": [{"US": (5, [(2, 0), (2, 6)])}]}
        raw, blocked, piers, roof = st._bridge_opening(xs, bridge, "US")
        self.assertEqual(raw, [(2, 6), (5, 0), (8, 6)])
        self.assertEqual(piers, [(4, 6)])
        self.assertEqual(blocked[1:5], [(4, 2), (4, 6), (6, 6), (6, 2)])
        self.assertEqual(roof[0][0], 2)
        self.assertEqual(roof[-1][0], 8)

    def test_global_bed_change_zero_is_an_explicit_setting(self):
        root = ET.fromstring('<Data><Bed_Change><Global_Parameters><Ch_E_Method Method="0"/>'
                             '<OB_D_Method Method="1"/></Global_Parameters></Bed_Change></Data>')
        with mock.patch.object(st, "h5") as h, mock.patch.object(st.hdf5_ras, "_ensure_group"), \
                mock.patch.object(st, "_set_f32_attr") as write:
            h.H5Gopen2.return_value = 12
            st._write_bed_methods(1, root)
            self.assertEqual(write.call_count, 2)
            write.assert_any_call(12, "Channel Erosion Method", 0)
            write.assert_any_call(12, "Overbank Deposition Method", 1)
            self.assertEqual(h.H5Gclose.call_count, 2)


if __name__ == "__main__":
    unittest.main()
