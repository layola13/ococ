ococ 0.1.225 (linux-x64, GitHub Actions built)

- Host sidebar panel is no longer all grey: labels use the base
  text color and each value is colored with the cxu thresholds
  (65/85): under 65% green, 65-84% yellow, 85%+ red, for CPU,
  RAM, APP and Disk; FPS follows cxu fpsColor (>=50 green,
  >=30 yellow, below red); Load is colored by load-per-core
  with the same 65/85 rule; unavailable readings stay muted.
  Same rules as the cxu-web top bar. Collapsed Host header
  summary is colored too.
- Includes 0.1.224: /cxu-web on spawns the host binary via
  OCOC_BIN (install.sh name/PATH independent), /priten-rule on
  without a model opens the model picker directly, Plugins
  panel Available/Failed sections with version numbers.

Lite16/lite10 are the lite trees with the version bumped.
Real-device retest pending.
