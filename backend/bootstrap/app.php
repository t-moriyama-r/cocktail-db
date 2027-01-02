<?php

use App\Http\Middleware\Idempotent;
use App\Http\Middleware\SiteBasicAuth;
use Illuminate\Foundation\Application;
use Illuminate\Foundation\Configuration\Exceptions;
use Illuminate\Foundation\Configuration\Middleware;
use Illuminate\Http\Request;

return Application::configure(basePath: dirname(__DIR__))
    ->withRouting(
        web: __DIR__.'/../routes/web.php',
        api: __DIR__.'/../routes/api.php',
        commands: __DIR__.'/../routes/console.php',
        health: '/up',
    )
    ->withMiddleware(function (Middleware $middleware): void {
        // mixhost の LiteSpeed の後ろで https を正しく判定するため
        $middleware->trustProxies(at: '*');
        // dev・stg を閉じる Basic 認証。/up や無い URL も含めて、ルートを決める前に確かめる(設定が空なら何もしない)
        $middleware->append(SiteBasicAuth::class);

        // 管理 API(/api/admin/*)。管理画面はログインで作ったセッションのクッキーで API を呼ぶので、公開の API と違い
        // セッションと CSRF の確かめ(web のグループ)を通してから、ログインしているかを確かめる
        $middleware->group('admin', ['web', 'auth']);
        // 管理画面の保存の冪等キー(#657。docs/decisions/admin-idempotency.md)。admin のグループの後に、作る保存の経路ごとに付ける
        $middleware->alias(['idempotent' => Idempotent::class]);
        // ログインの画面は SPA の中にあり、サーバーに login のルートは無い。既定の route('login') への転送をやめ、401 を返させる
        $middleware->redirectGuestsTo(fn () => null);
    })
    ->withExceptions(function (Exceptions $exceptions): void {
        $exceptions->shouldRenderJsonWhen(
            fn (Request $request) => $request->is('api/*') || $request->expectsJson(),
        );
    })->create();
