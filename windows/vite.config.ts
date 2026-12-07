import { defineConfig, type Plugin } from "vite";
import { readFileSync, readdirSync } from "node:fs";
import { resolve } from "node:path";

/// The scanned leather lives with the Mac app; serve it in dev and copy it
/// into the build, rather than keeping a second copy here.
const leather = resolve(__dirname, "../Sources/Birkin/Resources/Leather");

function leatherScans(): Plugin {
  const files = () => readdirSync(leather).filter((f) => /^[a-z]+-(normal|rough|ao)\.jpg$/.test(f));
  return {
    name: "birkin-leather",
    configureServer(server) {
      server.middlewares.use("/leather/", (req, res, next) => {
        const name = (req.url ?? "").replace(/^\//, "").split("?")[0];
        if (!files().includes(name)) return next();
        res.setHeader("Content-Type", "image/jpeg");
        res.end(readFileSync(resolve(leather, name)));
      });
      // Dev only: the page's errors, printed here (the window has no console).
      server.middlewares.use("/__log", (req, res) => {
        let body = "";
        req.on("data", (c: Buffer) => (body += c));
        req.on("end", () => {
          console.log("[page]", body);
          res.end();
        });
      });
    },
    generateBundle() {
      for (const name of files()) {
        this.emitFile({ type: "asset", fileName: `leather/${name}`, source: readFileSync(resolve(leather, name)) });
      }
    },
  };
}

export default defineConfig({
  plugins: [leatherScans()],
  clearScreen: false,
  server: { port: 5174, strictPort: true },
  build: { target: "es2022", chunkSizeWarningLimit: 1200 },
});
