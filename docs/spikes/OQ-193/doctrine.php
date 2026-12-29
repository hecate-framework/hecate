<?php
// Reference only (not part of the repository): Doctrine DBAL over pdo_pgsql, with the shapes and method of compare.lua.
require __DIR__ . '/vendor/autoload.php';

use Doctrine\DBAL\DriverManager;
use Doctrine\DBAL\Types\Type;

ini_set('memory_limit', '-1');
const ROWS = 200000;
const ROUNDS = 5;

$db = DriverManager::getConnection(['driver' => 'pdo_pgsql', 'host' => '127.0.0.1', 'port' => 54329, 'user' => 'postgres', 'dbname' => 'postgres']);
$platform = $db->getDatabasePlatform();

$series = ' FROM generate_series(1, ' . ROWS . ') g';
$wide = [];
for ($i = 1; $i <= 12; $i++) {
    $wide[] = "md5(g::text || '$i') AS c$i";
}
$shapes = [
    'narrow' => ['SELECT g::int4 AS a, (g * 2)::int4 AS b' . $series, []],
    'mixed' => ["SELECT g::int4 AS id, 'name-' || g AS name, (g / 3.0)::float8 AS score, (g % 2 = 0) AS flag,"
        . " timestamptz '2024-02-29 13:14:15+00' + g * interval '1 second' AS at" . $series, ['score' => 'float', 'at' => 'datetimetz_immutable']],
    'mixed_no_time' => ["SELECT g::int4 AS id, 'name-' || g AS name, (g / 3.0)::float8 AS score, (g % 2 = 0) AS flag" . $series, ['score' => 'float']],
    'wide' => ['SELECT ' . implode(', ', $wide) . $series, []],
];

function median(array $samples): float
{
    sort($samples);
    return $samples[intdiv(count($samples), 2)];
}

function fetch($db, $platform, string $sql, array $types): array
{
    $rows = $db->executeQuery($sql)->fetchAllAssociative();
    if ($types) {
        $converters = [];
        foreach ($types as $column => $type) {
            $converters[$column] = Type::getType($type);
        }
        foreach ($rows as &$row) {
            foreach ($converters as $column => $type) {
                $row[$column] = $type->convertToPHPValue($row[$column], $platform);
            }
        }
        unset($row);
    }
    return $rows;
}

echo 'PHP ', PHP_VERSION, ', DBAL ', Composer\InstalledVersions::getPrettyVersion('doctrine/dbal'), ', JIT ',
    (function_exists('opcache_get_status') && (opcache_get_status()['jit']['on'] ?? false)) ? 'on' : 'off', PHP_EOL;
$sample = fetch($db, $platform, str_replace((string) ROWS, '2', $shapes['mixed'][0]), $shapes['mixed'][1]);
echo 'types: ', implode(' ', array_map('get_debug_type', $sample[0])), PHP_EOL;

foreach ($shapes as $name => [$sql, $types]) {
    $out = [];
    foreach (['raw' => [], 'converted' => $types] as $label => $t) {
        fetch($db, $platform, $sql, $t);
        $wall = [];
        for ($i = 0; $i < ROUNDS; $i++) {
            gc_collect_cycles();
            $start = hrtime(true);
            $count = count(fetch($db, $platform, $sql, $t));
            $wall[] = (hrtime(true) - $start) / 1e9;
            assert($count === ROWS);
        }
        $out[] = sprintf('%s %8.0f rows/s', $label, ROWS / median($wall));
    }
    printf("%-14s %s\n", $name, implode('  ', $out));
}

$statement = $db->prepare('SELECT ?::int4 + 1');
$points = [
    'point simple' => fn () => $db->fetchOne('SELECT 1 + 1'),
    'point param' => fn () => $db->fetchOne('SELECT ?::int4 + 1', [41]),
    'point reused' => function () use ($statement) {
        $statement->bindValue(1, 41);
        return $statement->executeQuery()->fetchOne();
    },
];
foreach ($points as $name => $step) {
    $rates = [];
    for ($round = 0; $round < ROUNDS; $round++) {
        $n = 0;
        $start = hrtime(true);
        do {
            $step();
            $n++;
        } while (hrtime(true) - $start < 1e9);
        $rates[] = $n / ((hrtime(true) - $start) / 1e9);
    }
    printf("%-14s %8.0f q/s\n", $name, median($rates));
}
