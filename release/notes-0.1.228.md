ococ 0.1.228 (linux-x64, GitHub Actions built)

- Swarm preview cursor (user 2026-12-30): with the swarm
  session preview visible, the hardware cursor sat on the
  preview's Swarm line instead of in the main composer
  input. The session cursor row formula now subtracts the
  session.preview rows rendered below the footer, so the
  cursor stays in the composer however many preview rows
  show. Regression pinned in test_cursor (preview claim +
  typed text, cursor row equals the input row).
- Includes 0.1.227: old spawn-failed/interrupted swarm
  workers fold out of the preview/sidebar after 10 minutes
  instead of occupying it as residue.

Lite16/lite10 are the lite trees with the version bumped.
Real-device retest pending.

Lite16/lite10 bumped to 0.1.228.
