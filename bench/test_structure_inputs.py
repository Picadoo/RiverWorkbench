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
    def test_no_silent_removal_of_floodplain_encroachment(self):
        with tempfile.TemporaryDirectory() as folder:
            geo, flow, plan, deck = (Path(folder) / ("check." + x) for x in ("g01", "f01", "p01", "r01"))
            geo.write_text("River Reach=Main,Upper\nType RM Length L Ch R = 1 ,20,10,10,10\n"
                           "#Sta/Elev= 3\n       0       1       5       0      10       1\n"
                           "#Mann= 1 , 0 , 0\n       0    .035       0\nBank Sta=0,10\n")
            flow.write_text("Number of Profiles= 2\nProfile Names=low,high\n")
            deck.write_text("preserve")
            plan.write_text("Encroach Param=-1 ,10,10, 2 \nEncroach Node=20\n")
            with self.assertRaisesRegex(ValueError, "侵占"):
                st._synthesize_steady_r_file(deck, geo, flow, plan_path=plan)
            self.assertEqual(deck.read_text(), "preserve")

    def test_steady_ice_and_junction_records(self):
        with tempfile.TemporaryDirectory() as folder:
            geo, flow, deck = (Path(folder) / ("river." + x) for x in ("g01", "f01", "r01"))
            flow.write_text("Flow Title=Demo\nNumber of Profiles= 1\nProfile Names=low\n"
                            "River Rch & RM=River,Upper,30\n      10\n")
            def reach(name, link, start):
                text = f"River Reach=River,{name}\nJunct Up Dn={link}\n"
                for rs in (start, start - 10):
                    text += (f"Type RM Length L Ch R = 1 ,{rs},10,10,10\n"
                             "#Sta/Elev= 3\n       0       1       5       0      10       1\n"
                             "#Mann= 1 , 0 , 0\n       0    .035       0\nBank Sta=0,10\n"
                             "Ice Thickness=,1.25,\nIce Mann=,.06,\nIce Is Channel=-1\n")
                return text
            for key in ("Junc", "Junct"):
                with self.subTest(key=key):
                    geo.write_text("Junct Name=Merge\nJunct Desc=Merge,-1,-1,-1\n"
                                   "Up River,Reach=River,Upper\nUp River,Reach=River,Branch\n"
                                   "Dn River,Reach=River,Lower\n"
                                   f"{key} L&A=35,\n{key} L&A=25,37\n" +
                                   reach("Upper", ",Merge", 30) + reach("Branch", ",Merge", 30) +
                                   reach("Lower", "Merge,", 10))
                    st._synthesize_steady_r_file(deck, geo, flow)
                    lines = deck.read_text().splitlines()
                    self.assertIn("      35      35      35      25      25      25", lines)
                    self.assertTrue(any(x.endswith("      37") and "       T" in x for x in lines))
                    self.assertEqual(sum(x.split()[:3] == ["0", "1.25", "0"] for x in lines), 6)
                    self.assertEqual(sum(len(x.split()) == 9 and x.split()[6] == "T" for x in lines), 6)

    def test_steady_lateral_preserves_crest_and_rejects_unknown_connections(self):
        node = dict(reach="Branch", rm="20")
        data = {"Hagers EQN": "1,2,8,.001,", "Pos": "3", "WSCriteria": "-1",
                "WD": "12", "Distance": "7", "Coef": "2"}
        crest = [(i * 5., 10. - .1 * i) for i in range(7)]
        lines = st._steady_hager_record(node, data, crest, .01)
        self.assertEqual(lines[2][8:16].strip(), "7")
        self.assertEqual(lines[2][24:40].split(), ["4", "7"])
        self.assertEqual(lines[6].split(), ["25", "9.5", "30", "9.4"])
        for bad in ({"End": "R,R,10"}, {"Design EG": "0", "Is Ogee": "-1"}, {"WSCriteria": "0"},
                    {"Distance": "-1"}, {"TW Multiple XS": "-1"}, {"Hagers EQN": "1,2,8,.001,12"},
                    {"WD": "nan"}, {"Type": "1"}, {"Connection Pos and Dist": "1,50"}):
            self.assertIsNone(st._steady_hager_record(node, {**data, **bad}, crest, .01))
        self.assertIsNone(st._steady_hager_record(node, data, crest[::-1], .01))

    def test_missing_steady_inputs_never_borrow_a_different_plan(self):
        with tempfile.TemporaryDirectory() as folder:
            src = Path(folder) / "source"
            src.mkdir()
            (src / "demo.prj").write_text(
                "Proj Title=Demo\nCurrent Plan=p01\nPlan File=p01\nUS Customary Units\n", encoding="ascii")
            (src / "demo.p01").write_text("Plan Title=Missing\nFlow File=f01\nGeom File=g01\n", encoding="ascii")
            (src / "demo.r02").write_text("other plan\n", encoding="ascii")
            out = Path(folder) / "run"
            with self.assertRaisesRegex(ValueError, "demo.r01"):
                st.stage_plan(src, "p01", out, project_stem="demo")
            self.assertFalse((out / "demo.r01").exists())

    def test_steady_builder_does_not_drop_structures(self):
        with tempfile.TemporaryDirectory() as folder:
            geom, flow, deck = (Path(folder) / ("demo." + x) for x in ("g01", "f01", "r01"))
            def section(rs):
                return (f"Type RM Length L Ch R = 1 ,{rs},10,10,10\n"
                        "#Sta/Elev= 3\n       0       1       5       0      10       1\n"
                        "#Mann= 1 , 0 , 0\n       0    .035       0\nBank Sta=0,10\n")
            for code in (2, 3, 4, 5, 6):
                with self.subTest(code=code):
                    geom.write_text("River Reach=River,Branch\n" + section(30) +
                                    f"Type RM Length L Ch R = {code} ,25,,,\n" + section(20),
                                    encoding="ascii")
                    deck.write_text("preserve", encoding="ascii")
                    with self.assertRaisesRegex(ValueError, "25"):
                        st._synthesize_steady_r_file(deck, geom, flow)
                    self.assertEqual(deck.read_text(), "preserve")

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
