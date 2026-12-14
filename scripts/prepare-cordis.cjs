const { mkdir, writeFile } = require("node:fs/promises");
const { join } = require("node:path");

// Cordis otherwise creates these project-scoped resolver files on first launch,
// after the app's resource seal has been generated.
module.exports = async ({ appOutDir, packager }) => {
  const directory = join(
    appOutDir,
    packager.appInfo.productFilename + ".app",
    "Contents", "Resources", "app", ".cordis",
  );
  await mkdir(directory, { recursive: true });
  await writeFile(join(directory, ".gitignore"), "# created by cordis automatically\n*\n");
  await writeFile(join(directory, "resolve.mjs"), "export default (specifier) => import.meta.resolve(specifier)\n");
};
