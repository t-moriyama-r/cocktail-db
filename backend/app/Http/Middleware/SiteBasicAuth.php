<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

/**
 * サイトの全体にかける Basic 認証(dev・stg。#853)。
 *
 * dev・stg は、サーバーの設定(README の「dev 環境・stg 環境」)で閉じている。同じ資格情報をアプリでも確かめて、二重にする。
 * 設定(config/site.php の basic_auth)が空なら何もしない。本番・手元・CI は空のまま動かす。
 *
 * アプリを通らない静的なファイル(ビルドした JS・CSS、/storage の画像)は、ここでは確かめられない。
 */
final class SiteBasicAuth
{
    /** サーバーの設定が返す 401 と見分けるための名前。デプロイの動作確認(deploy-env.yml)も見る */
    public const REALM = 'cocktail-db app';

    /**
     * @param  Closure(Request): Response  $next
     */
    public function handle(Request $request, Closure $next): Response
    {
        $expected = config('site.basic_auth');
        if (! is_string($expected) || $expected === '') {
            return $next($request);
        }

        $given = $request->getUser().':'.$request->getPassword();
        if (! hash_equals($expected, $given)) {
            return response('Unauthorized', 401, ['WWW-Authenticate' => 'Basic realm="'.self::REALM.'"']);
        }

        return $next($request);
    }
}
