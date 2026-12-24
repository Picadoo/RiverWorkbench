"""Run with native HDF5 libraries configured and both executables built."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent / "dropin_suite"))
import ras_plan_stager as st

ENGINE = st.REPO_ROOT / "dist_reconstructed" / "HEC-RAS" / "7.0.2" / "x64" / "RasUnsteady.exe"


class BoundaryTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.path = Path(temp.name) / "sample.u01"
        self.info = {
            "boundary_source": str(self.path),
            "tmp_hdf": str(self.path.with_suffix(".p01.tmp.hdf")),
            "simulation_start": "01Jan2000 00:00:00",
            "areas_2d": ["Valley"],
        }

    def test_restart_is_not_silently_ignored(self):
        for enabled in ["-1 ", "1", "True"]:
            with self.subTest(enabled=enabled):
                self.path.write_text(f"Use Restart={enabled}\n", encoding="ascii")
                with self.assertRaisesRegex(ValueError, "重启文件"):
                    st.finalize_unsteady_boundaries(self.info)

    def test_enabled_grid_requires_support(self):
        self.path.write_text("Precipitation Mode=Enable\nMet BC=Precipitation|Mode=Gridded\n", encoding="ascii")
        with self.assertRaisesRegex(ValueError, "网格降雨"):
            st.finalize_unsteady_boundaries(self.info)

    def test_local_rain_is_independent_of_meteorology_switch(self):
        self.path.write_text(
            "Boundary Location=,,,,,Valley,,\nInterval=1HOUR\nPrecipitation Hydrograph= 2 \n"
            "      .1       0\nPrecipitation Mode=Disable\nMet BC=Precipitation|Mode=Gridded\n",
            encoding="ascii",
        )
        key = "Event Conditions/Unsteady/Boundary Conditions/Precipitation Hydrographs/2D: Valley"
        with mock.patch.object(st, "_populate_unsteady_bcs_from_u") as fill:
            with mock.patch.object(st.hdf5_ras, "list_hdf_paths", return_value=[key]):
                st.finalize_unsteady_boundaries(self.info)
                fill.assert_called_once_with(Path(self.info["tmp_hdf"]), self.path, self.info["simulation_start"])
            with mock.patch.object(st.hdf5_ras, "list_hdf_paths", return_value=[]):
                with self.assertRaisesRegex(ValueError, "降雨过程未写入"):
                    st.finalize_unsteady_boundaries(self.info)

    def test_unsupported_geometry_preserves_previous_results(self):
        h = st.h5
        f = Path(self.info["tmp_hdf"])
        fid = h.H5Fcreate(str(f).encode(), 2, 0, 0)
        self.assertGreaterEqual(fid, 0)
        try:
            st.hdf5_ras._ensure_group(fid, "/Geometry/2D Flow Areas/Names")
            st.hdf5_ras._ensure_group(fid, "/Results/Unsteady/Existing")
        finally:
            h.H5Fclose(fid)
        (f.parent / "sample.b01").write_text(
            "Computational Time Window\n  Start Date/Time       = 01Jan2000 0000\n"
            "  End Date/Time         = 01Jan2000 0100\n", encoding="ascii",
        )
        res = subprocess.run([ENGINE, f.name, "x01"], cwd=f.parent, capture_output=True, timeout=30)
        self.assertNotEqual(res.returncode, 0)
        self.assertIn(b"Unsupported 2D geometry", res.stdout)
        self.assertNotIn(b"Finished Unsteady Flow Simulation", res.stdout)
        self.assertIn("Results/Unsteady/Existing", st.hdf5_ras.list_hdf_paths(f))


if __name__ == "__main__":
    unittest.main()
