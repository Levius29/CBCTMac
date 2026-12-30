"""Synthetic tests only. Run from Worker with python -m unittest test_dental_worker."""
import unittest
import numpy as np
from dental_worker import image_geometry, same_geometry, apply_brush, surfaces


class GeometryTests(unittest.TestCase):
    def setUp(self):
        # Rotated, anisotropic and translated physical LPS transform.
        self.affine = np.array([[0., -0.5, 0., 20.],
                                [0.25, 0., 0., -10.],
                                [0., 0., 1., 3.],
                                [0., 0., 0., 1.]])

    def test_brush_lps_anisotropic(self):
        mask = np.zeros((9, 9, 9), dtype=np.uint8)
        center = (self.affine @ [4, 4, 4, 1])[:3]
        stroke = {"label": 5, "center": dict(zip("xyz", center)), "radiusMM": 0.51, "erase": False}
        apply_brush(mask, self.affine, stroke)
        self.assertEqual(mask[4, 4, 4], 5)
        self.assertEqual(mask[6, 4, 4], 5)
        self.assertEqual(mask[4, 5, 4], 5)
        self.assertEqual(mask[4, 4, 5], 0)
        self.assertEqual(mask[7, 4, 4], 0)
        mask[4, 4, 4] = 2
        apply_brush(mask, self.affine, stroke)
        self.assertEqual(mask[4, 4, 4], 2)
        stroke["erase"] = True
        apply_brush(mask, self.affine, stroke)
        self.assertEqual(np.count_nonzero(mask == 5), 0)
        self.assertEqual(mask[4, 4, 4], 2)

    def test_surfaces_in_physical_mm(self):
        mask = np.zeros((8, 8, 8), dtype=np.uint8)
        mask[2:4, 3:5, 1:3] = 5
        result = list(surfaces(mask, self.affine))
        self.assertEqual([x["label"] for x in result], [1, 2, 3, 4, 5])
        self.assertTrue(all(x["mesh"] is None for x in result[:4]))
        vertices = np.array([[v[k] for k in "xyz"] for v in result[-1]["mesh"]["vertices"]])
        np.testing.assert_allclose(vertices.min(axis=0), [17.75, -9.625, 3.5])
        np.testing.assert_allclose(vertices.max(axis=0), [18.75, -9.125, 5.5])

    def test_ras_to_lps_and_geometry_rejection(self):
        import nibabel as nib
        ras = np.diag([-1., -1., 1., 1.]) @ self.affine
        a = nib.Nifti1Image(np.zeros((8, 8, 8), dtype=np.uint8), ras)
        a.header.set_xyzt_units("mm")
        np.testing.assert_allclose(image_geometry(a), self.affine, atol=1e-6)
        b = nib.Nifti1Image(np.zeros((8, 8, 8), dtype=np.uint8), ras.copy())
        b.header.set_xyzt_units("mm")
        same_geometry(a, b)
        translated = ras.copy()
        translated[0, 3] += 0.1
        b = nib.Nifti1Image(np.zeros((8, 8, 8), dtype=np.uint8), translated)
        b.header.set_xyzt_units("mm")
        with self.assertRaises(ValueError):
            same_geometry(a, b)


if __name__ == "__main__":
    unittest.main()
