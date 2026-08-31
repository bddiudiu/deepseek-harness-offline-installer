# Third-party notices

This repository contains installer and packaging code. Its release bundles also
contain the following independently licensed software:

- DeepSeek Harness (`@deepseek-ai/dsh`), copyright DeepSeek, MIT License.
- Node.js, distributed under the Node.js license and the licenses of its bundled
  dependencies.
- pnpm, MIT License.
- The npm dependency closure recorded in `runtime-package/package-lock.json`.

Every generated bundle includes the exact upstream `LICENSE`, `SAFETY.md`, and
`THIRD_PARTY_NOTICES.md` files from the pinned DeepSeek Harness commit under
`licenses/deepseek-harness/`. Package-level license files remain inside the
bundled `node_modules` tree. Node.js license files remain inside
`runtime/node/`.

This installer project is independent from DeepSeek AI. “DeepSeek” and related
names and marks belong to their respective owners.
