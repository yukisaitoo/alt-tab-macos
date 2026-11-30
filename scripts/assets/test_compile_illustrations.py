import tempfile
import unittest
from pathlib import Path
from compile_illustrations import compile_assets


class CompileIllustrationsTests(unittest.TestCase):
    def compile(self, body):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'example.svg').write_text('<svg xmlns="http://www.w3.org/2000/svg" width="100" height="60">' + body + '</svg>')
            return compile_assets(root, root / 'output')

    def test_rejects_unsupported_effect_instead_of_dropping_it(self):
        with self.assertRaisesRegex(ValueError, 'Unsupported'):
            self.compile('<rect width="20" height="20" filter="url(#shadow)"/>')

    def test_rejects_external_bitmap(self):
        with self.assertRaisesRegex(ValueError, 'Only embedded JPEGs'):
            self.compile('<image width="20" height="20" href="file:///private/photo.jpg"/>')

    def test_rejects_recursive_reference(self):
        with self.assertRaisesRegex(ValueError, 'Cyclic'):
            self.compile('<defs><g id="cycle"><use href="#cycle"/></g></defs><use href="#cycle"/>')

    def test_inherited_fill_survives_use_and_identical_nodes_are_shared(self):
        archive = self.compile('<defs><rect id="box" width="10" height="10"/></defs><use href="#box" fill="#f00"/><use href="#box" fill="#f00"/>')
        root = archive['nodes'][archive['scenes']['example']['root']]
        self.assertEqual(root['children'][0], root['children'][1])
        leaf = archive['nodes'][archive['nodes'][root['children'][0]]['children'][0]]
        self.assertEqual(leaf['fill'], [1, 0, 0, 1])

    def test_rejects_duplicate_ids(self):
        with self.assertRaisesRegex(ValueError, 'Duplicate'):
            self.compile('<rect id="box"/><circle id="box"/>')


if __name__ == '__main__':
    unittest.main()
