<?php
// STATIC INSPECTION. config.php is read as TEXT and lexed with token_get_all(); it is never include()d, require()d, eval()d or otherwise executed.
// Output is facts only: no secret, token, ntfy topic or e-mail address is ever printed. Anything that is not a plain literal is reported as NON-LITERAL / UNDETERMINED, never evaluated.
$f = $argv[1] ?? '';
function out($k, $v) { echo $k, ': ', $v, "\n"; }
if (!function_exists('token_get_all') || !function_exists('filter_var')) { out('INSPECTION', 'UNAVAILABLE (tokenizer or filter extension missing)'); exit(3); }
$st = ($f === '') ? false : @lstat($f);
if ($st === false || is_link($f) || !is_file($f) || $st['size'] > 262144) { out('config.php', 'UNREADABLE_OR_UNEXPECTED (missing, symlink, not a regular file, or larger than 256 KiB)'); exit(2); }
$src = @file_get_contents($f);
if ($src === false) { out('config.php', 'UNREADABLE'); exit(2); }
if (strpos($src, "\0") !== false) { out('config.php', 'NOT_TEXT (NUL byte)'); exit(2); }
$raw = @token_get_all($src);
$t = [];
foreach ($raw as $x) {
  if (is_array($x)) { if (in_array($x[0], [T_WHITESPACE, T_COMMENT, T_DOC_COMMENT, T_OPEN_TAG], true)) continue; $t[] = [$x[0], $x[1]]; }
  else $t[] = [null, $x];
}
$n = count($t);
$inline = false; $danger = false; $other = 0; $dyn = 0;
foreach ($t as $x) {
  if ($x[0] === T_INLINE_HTML || $x[0] === T_CLOSE_TAG) $inline = true;
  if (in_array($x[0], [T_EVAL, T_INCLUDE, T_INCLUDE_ONCE, T_REQUIRE, T_REQUIRE_ONCE, T_EXIT, T_FUNCTION, T_CLASS, T_NEW], true) || $x[1] === '`') $danger = true;
}
function lit(array $a, string $cfgdir) {   // returns ['s'|'n'|'b'|'z'|'a', value] or null when not a plain literal
  $c = count($a);
  if ($c === 1) {
    [$ty, $tx] = $a[0];
    if ($ty === T_CONSTANT_ENCAPSED_STRING) {
      $q = $tx[0]; $in = substr($tx, 1, -1);
      if ($q === "'") return ['s', str_replace(["\\\\", "\\'"], ["\\", "'"], $in)];
      if (strpbrk($in, '\\$') !== false) return null;
      return ['s', $in];
    }
    if ($ty === T_LNUMBER || $ty === T_DNUMBER) return ['n', $tx];
    if ($ty === T_STRING) { $l = strtolower($tx); if ($l === 'true') return ['b', true]; if ($l === 'false') return ['b', false]; if ($l === 'null') return ['z', null]; }
    if ($ty === T_DIR) return ['s', $cfgdir];
    return null;
  }
  if ($c === 3 && $a[0][0] === T_DIR && $a[1][1] === '.' && $a[2][0] === T_CONSTANT_ENCAPSED_STRING && $a[2][1][0] === "'") return ['s', $cfgdir . str_replace(["\\\\", "\\'"], ["\\", "'"], substr($a[2][1], 1, -1))];
  // array literal: array( ... ) or [ ... ] holding only plain literals (optionally with => keys)
  $first = $a[0][1]; $isarr = (($a[0][0] === T_ARRAY && ($a[1][1] ?? '') === '(' && end($a)[1] === ')') || ($first === '[' && end($a)[1] === ']'));
  if ($isarr) {
    $body = array_slice($a, ($first === '[') ? 1 : 2, -1); $cnt = 0; $cur = []; $ok = true;
    $flush = function () use (&$cur, &$cnt, &$ok, $cfgdir) { if ($cur) { $v = $cur; $p = null; foreach ($v as $i => $z) if ($z[1] === '=>') $p = $i; if ($p !== null) $v = array_slice($v, $p + 1); if (lit($v, $cfgdir) === null) $ok = false; $cnt++; $cur = []; } };
    foreach ($body as $z) { if ($z[1] === ',') $flush(); else $cur[] = $z; }
    $flush();
    return $ok ? ['a', $cnt] : null;
  }
  return null;
}
$defs = []; $cnt = [];   // NAME => ['plain' => bool, 'lit' => ...|null]; $cnt = how many times NAME is defined textually (anything above 1 is AMBIGUOUS)
$bd = []; $dpt = 0;   // brace depth before each token: a define() inside any { } block (if/else/function/class) is "nested", never "plain"
foreach ($t as $k => $x) { if ($x[0] === null && $x[1] === '}') $dpt--; $bd[$k] = $dpt; if ($x[0] === null && $x[1] === '{') $dpt++; }
for ($i = 0; $i < $n; $i++) {
  $isDefine = ($t[$i][0] === T_STRING && strtolower($t[$i][1]) === 'define' && ($t[$i + 1][1] ?? '') === '(');
  $isConst = ($t[$i][0] === T_CONST && ($t[$i + 1][0] ?? null) === T_STRING && ($t[$i + 2][1] ?? '') === '=');
  if (!$isDefine && !$isConst) continue;
  $plain = ($bd[$i] === 0) && (($i === 0) || in_array($t[$i - 1][1], [';', '}'], true));
  if ($isDefine) {
    $j = $i + 2; $depth = 1; $args = [[]]; 
    for (; $j < $n; $j++) { $s = $t[$j][1]; if (($t[$j][0] === null) && ($s === '(' || $s === '[')) $depth++; if (($t[$j][0] === null) && ($s === ')' || $s === ']')) { $depth--; if ($depth === 0) break; } if ($depth === 1 && $s === ',' && $t[$j][0] === null) { $args[] = []; continue; } $args[count($args) - 1][] = $t[$j]; }
    if ($j >= $n) { $dyn++; continue; }
    if (count($args[0]) !== 1 || $args[0][0][0] !== T_CONSTANT_ENCAPSED_STRING) { $dyn++; continue; }
    $name = substr($args[0][0][1], 1, -1); $val = $args[1] ?? [];
  } else {
    $name = $t[$i + 1][1]; $j = $i + 3; $val = [];
    for (; $j < $n && $t[$j][1] !== ';'; $j++) $val[] = $t[$j];
  }
  $cnt[$name] = ($cnt[$name] ?? 0) + 1;
  if (!isset($defs[$name])) $defs[$name] = ['plain' => $plain, 'lit' => lit($val, dirname($f))];
}
// anything else at statement level that is not a define()/const is counted only (never evaluated)
$other = 0; $depth = 0; $stmt = [];
foreach ($t as $x) { if ($x[0] === null && $x[1] === ';' && $depth === 0) { if ($stmt) { $h = $stmt[0]; if (!(($h[0] === T_STRING && strtolower($h[1]) === 'define') || $h[0] === T_CONST || $h[0] === T_DECLARE)) $other++; } $stmt = []; continue; } if ($x[0] === null && ($x[1] === '(' || $x[1] === '[' || $x[1] === '{')) $depth++; if ($x[0] === null && ($x[1] === ')' || $x[1] === ']' || $x[1] === '}')) $depth--; $stmt[] = $x; }
if ($stmt) $other++;
out('tokenizer', 'ok (static lexing only; nothing executed)');
out('constructs', 'other_statements=' . $other . ' dynamic_defines=' . $dyn . ' inline_html_or_close_tag=' . ($inline ? 'yes' : 'no') . ' include_eval_exit_function_class_or_backtick=' . ($danger ? 'yes' : 'no'));
$caveat = ($dyn > 0 || $danger || $other > 0) ? ' [config has non-define content: an undefined-by-name flag cannot be proven absent at run time]' : '';
foreach (['ND_PUSH_DISABLE', 'ND_MAIL_DISABLE', 'ND_TEST_FAULTS', 'ND_ALLOW_QUERY_TOKEN'] as $c) {
  if (isset($defs[$c])) out($c, 'DEFINED textually' . ($cnt[$c] > 1 ? ' ' . $cnt[$c] . ' times (AMBIGUOUS)' : '') . ($defs[$c]['plain'] ? '' : ' (inside conditional/nested code)') . ' (must be absent in production)');
  else out($c, 'absent by name' . $caveat);
}
function show(array $defs, string $c, callable $fmt) { global $cnt; if (!isset($defs[$c])) return 'ABSENT'; if (($cnt[$c] ?? 0) > 1) return 'AMBIGUOUS: defined ' . $cnt[$c] . ' times (no value is chosen or shown; owner must resolve)'; $d = $defs[$c]; if ($d['lit'] === null) return 'defined, NON-LITERAL (not evaluated: UNDETERMINED)'; return ($d['plain'] ? '' : 'defined conditionally; ') . $fmt($d['lit']); }
out('NEPSE_PUSH_SUBJECT', show($defs, 'NEPSE_PUSH_SUBJECT', function ($l) { if ($l[0] === 's' && strlen($l[1]) <= 120 && preg_match('#^https://[A-Za-z0-9.-]+(/[A-Za-z0-9._~/-]*)?$#', $l[1])) return 'defined, ' . $l[1]; return 'defined, value not shown (not a plain https URL, or not a string)'; }));
foreach (['ALERT_EMAIL', 'ALERT_FROM'] as $c) out($c, show($defs, $c, function ($l) { if ($l[0] !== 's') return 'defined, NOT a string'; return filter_var($l[1], FILTER_VALIDATE_EMAIL) ? 'defined, valid address (not shown)' : 'defined, NOT a valid address (not shown)'; }));
out('NTFY_TOPIC', show($defs, 'NTFY_TOPIC', function ($l) { return ($l[0] === 's' && $l[1] === '') ? 'defined, empty' : 'defined, set (not shown)'; }));
out('ND_TRUSTED_PROXIES', show($defs, 'ND_TRUSTED_PROXIES', function ($l) { return $l[0] === 'a' ? 'defined, ' . $l[1] . ' entries' : 'defined, not an array literal'; }));
foreach (['NEPSE_SECRET', 'NEPSE_TOKEN', 'NEPSE_SETUP'] as $c) out($c, !isset($defs[$c]) ? 'MISSING' : show($defs, $c, function ($l) { return ($l[0] === 's' && $l[1] !== '') ? 'defined, non-empty (not shown)' : 'defined, EMPTY or not a string'; }));
$dd = $defs['NEPSE_DATA'] ?? null;
if ($dd === null) out('NEPSE_DATA resolves to <app>/data', 'NO (not defined)');
elseif (($cnt['NEPSE_DATA'] ?? 0) > 1) out('NEPSE_DATA resolves to <app>/data', 'UNDETERMINED (AMBIGUOUS: defined ' . $cnt['NEPSE_DATA'] . ' times)');
elseif ($dd['lit'] === null || $dd['lit'][0] !== 's') out('NEPSE_DATA resolves to <app>/data', 'UNDETERMINED (non-literal expression; not evaluated)');
else { $a = @realpath($dd['lit'][1]); $b = @realpath(dirname($f) . '/data'); out('NEPSE_DATA resolves to <app>/data', ($a !== false && $a === $b) ? 'yes' : 'NO'); }
$imp = ['ND_PUSH_DISABLE', 'ND_MAIL_DISABLE', 'ND_TEST_FAULTS', 'ND_ALLOW_QUERY_TOKEN', 'NEPSE_PUSH_SUBJECT', 'ALERT_EMAIL', 'ALERT_FROM', 'NTFY_TOPIC', 'ND_TRUSTED_PROXIES', 'NEPSE_SECRET', 'NEPSE_TOKEN', 'NEPSE_SETUP', 'NEPSE_DATA'];
$ambi = []; foreach ($imp as $c) if (($cnt[$c] ?? 0) > 1) $ambi[] = $c;
$others = 0; foreach ($cnt as $nm => $k2) if ($k2 > 1 && !in_array($nm, $imp, true)) $others++;
out('AMBIGUOUS_CONSTANTS', count($ambi) . ($ambi ? ' (' . implode(', ', $ambi) . ')' : '') . '; other duplicated names (not listed): ' . $others);
if ($ambi) exit(4);
