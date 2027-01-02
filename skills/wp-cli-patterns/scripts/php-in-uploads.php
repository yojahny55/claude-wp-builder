<?php
/**
 * Which PHP files under uploads would run something? SEC-029 of the security auditor.
 *
 * Usage: php php-in-uploads.php <uploads-dir>      (plain PHP, WordPress is not loaded)
 *
 * `find -name "*.php"` reported every plugin's empty guard file as a CRITICAL backdoor, and the
 * one real file drowned among them. This reads each file with PHP's own tokenizer:
 *   EXECUTABLE <path>  it holds code that runs, or it could not be read
 *   inert              empty, only comments or text, stops at once (`exit;`), or keeps data
 *                      behind __halt_compiler(); counted, never listed
 * Symlinks are followed once. Exit: 0 done (findings or not); 2 the directory cannot be read.
 * PHP 7.4 floor.
 */

if ( PHP_SAPI !== 'cli' ) {
	exit;
}
$dir = isset( $argv[1] ) ? $argv[1] : '';
if ( '' === $dir || ! is_dir( $dir ) || ! is_readable( $dir ) || ! function_exists( 'token_get_all' ) ) {
	fwrite( STDERR, "UNMEASURED: cannot read '$dir', or this PHP has no tokenizer\n" );
	exit( 2 );
}

function pinu_runs( $file ) {
	$code = @file_get_contents( $file );
	if ( false === $code ) {
		return true;
	}
	$quiet = array( T_OPEN_TAG, T_CLOSE_TAG, T_WHITESPACE, T_COMMENT, T_DOC_COMMENT, T_INLINE_HTML );
	$tokens = token_get_all( $code );
	foreach ( $tokens as $i => $t ) {
		// `<?` is text to a command line with short_open_tag off, and code to a web server with it on.
		// Only a real XML declaration is spared: `<?xml: system()` is a goto label and then a call.
		if ( is_array( $t ) && T_INLINE_HTML === $t[0] && preg_match( '/<\?(?!xml\s+version\s*=)/i', $t[1] ) ) {
			return true;
		}
		if ( is_array( $t ) && in_array( $t[0], $quiet, true ) || ';' === $t ) {
			continue;
		}
		// The first statement ends the script: what follows is never reached. An argument could
		// be a call, so only a bare exit counts.
		if ( is_array( $t ) && T_HALT_COMPILER === $t[0] ) {
			return false;
		}
		if ( is_array( $t ) && T_EXIT === $t[0] ) {
			$rest = '';
			foreach ( array_slice( $tokens, $i, 8 ) as $r ) {
				$rest .= is_array( $r ) ? $r[1] : $r;
			}
			return ! preg_match( '/^(?:exit|die)\s*(?:\(\s*\))?\s*(?:;|\?>|$)/i', $rest );
		}
		return true;
	}
	return false;
}

$inert = 0;
$found = 0;
$seen  = array( realpath( $dir ) => true );
try {
	$flags = FilesystemIterator::SKIP_DOTS | FilesystemIterator::FOLLOW_SYMLINKS;
	$tree  = new RecursiveCallbackFilterIterator( new RecursiveDirectoryIterator( $dir, $flags ), function ( $f ) use ( &$seen ) {
		if ( ! $f->isDir() ) {
			return true;
		}
		$real = $f->getRealPath();
		if ( false === $real || isset( $seen[ $real ] ) ) {
			return false;
		}
		$seen[ $real ] = true;
		return true;
	} );
	foreach ( new RecursiveIteratorIterator( $tree ) as $file ) {
		if ( ! preg_match( '/\.(?:php\d?|phtml|phps|phar|pht)$/i', $file->getFilename() ) ) {
			continue;
		}
		if ( pinu_runs( $file->getPathname() ) ) {
			echo 'EXECUTABLE ' . $file->getPathname() . "\n";
			$found++;
		} else {
			$inert++;
		}
	}
} catch ( UnexpectedValueException $e ) {
	fwrite( STDERR, 'UNMEASURED: ' . $e->getMessage() . "\n" );
	exit( 2 );
}
echo "php-in-uploads: $found executable, $inert inert\n";
