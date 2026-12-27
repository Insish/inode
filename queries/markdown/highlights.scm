; extends

; Include the space after the heading marker.
((atx_heading
  . (_) @conceal
  (inline))
  (#offset! @conceal 0 0 0 1)
  (#set! conceal ""))

((fenced_code_block_delimiter) @conceal
  (#set! conceal ""))

((fenced_code_block
  (fenced_code_block_delimiter) @conceal
  . (block_continuation))
  (#set! conceal_lines ""))

((fenced_code_block
  (fenced_code_block_delimiter) @conceal .)
  (#set! conceal_lines ""))
