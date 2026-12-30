-- Request text must survive both projection and drawing.
local gap = (" "):rep(240)
return {
  { "ordinary", "go test ./... && echo '你好'" },
  { "OSC", "echo \27]0;payload\7", [[echo \x1b]0;payload\x07]] },
  { "CSI", "\27[2Kls", [[\x1b[2Kls]] },
  { "controls", "\0\r\t\127\194\155", [[\x00\x0d\t\x7f\u{9b}]] },
  { "bidi", "a\226\128\174b\226\129\169", [[a\u{202e}b\u{2069}]] },
  { "zero width", "a\226\128\139b\226\128\141\239\187\191", [[a\u{200b}b\u{200d}\u{feff}]] },
  { "format", "\194\173\226\129\160", [[\u{ad}\u{2060}]] },
  { "invalid", "a\255\192\128\237\160\128b\230\151", [[a\xff\xc0\x80\xed\xa0\x80b\xe6\x97]] },
  { "spaces", "echo '" .. gap .. "tail'" },
}
