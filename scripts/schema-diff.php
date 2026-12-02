<?php

// Laravel: compares the live database schema against migration files (read-only).
// Usage: php .ai\schema-diff.php <app-dir>   (default: .)
// 1) Columns: runs migrations in an in-memory SQLite database and compares column by column against live tables.
// 2) FULLTEXT: SQLite does not create FULLTEXT indexes; fullText(...) calls in migrations are compared separately against live indexes.

$site = rtrim($argv[1] ?? '.', '\\/');
require $site.'/vendor/autoload.php';
$app = require $site.'/bootstrap/app.php';
$app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();

use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

$base = fn (string $t) => str_contains($t, '.') ? substr($t, strrpos($t, '.') + 1) : $t;

$liveConn = config('database.default');
$live = [];
foreach (Schema::getTableListing() as $t) {
    $live[$base($t)] = Schema::getColumnListing($base($t));
}

config(['database.connections.schema_probe' => ['driver' => 'sqlite', 'database' => ':memory:', 'prefix' => '', 'foreign_key_constraints' => true]]);
Artisan::call('migrate', ['--database' => 'schema_probe', '--force' => true]);

$problems = 0;
foreach (Schema::connection('schema_probe')->getTableListing() as $t) {
    $name = $base($t);
    if ($name === 'migrations') {
        continue;
    }
    if (! isset($live[$name])) {
        echo "MISSING TABLE: $name".PHP_EOL;
        $problems++;

        continue;
    }
    $fresh = Schema::connection('schema_probe')->getColumnListing($name);
    $missing = array_diff($fresh, $live[$name]);
    $extra = array_diff($live[$name], $fresh);
    if ($missing || $extra) {
        echo "$name: missing=[".implode(',', $missing).'] extra=['.implode(',', $extra).']'.PHP_EOL;
        $problems++;
    }
}

// FULLTEXT: declarations in migrations (rough parse: table from the preceding Schema::create/table call)
$declared = [];
foreach (glob($site.'/database/migrations/*.php') as $file) {
    $code = file_get_contents($file);
    if (! preg_match_all("/Schema::(?:create|table)\(\s*'(\w+)'|fullText\(\s*(\[[^\]]*\]|'[^']+')/", $code, $m, PREG_SET_ORDER)) {
        continue;
    }
    $table = null;
    foreach ($m as $hit) {
        if ($hit[1] !== '') {
            $table = $hit[1];
        } elseif ($table !== null) {
            preg_match_all("/'(\w+)'/", $hit[2], $cols);
            $declared[] = $table.'('.implode(',', $cols[1]).')';
        }
    }
}
if ($declared !== [] && DB::connection($liveConn)->getDriverName() !== 'sqlite') {
    $liveFt = [];
    foreach (array_keys($live) as $t) {
        foreach (Schema::getIndexes($t) as $i) {
            if (strtolower((string) $i['type']) === 'fulltext') {
                $liveFt[] = $t.'('.implode(',', $i['columns']).')';
            }
        }
    }
    foreach (array_diff(array_unique($declared), $liveFt) as $ft) {
        echo "MISSING FULLTEXT: $ft".PHP_EOL;
        $problems++;
    }
}

echo $problems === 0 ? 'Schema matches migrations.'.PHP_EOL : "$problems difference(s) found.".PHP_EOL;
exit($problems === 0 ? 0 : 1);
