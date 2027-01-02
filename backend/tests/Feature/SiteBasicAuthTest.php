<?php

// dev・stg の全体にかける Basic 認証(App\Http\Middleware\SiteBasicAuth)

it('TC-853-01: 設定が空なら、資格情報が無くても今までどおり返す', function (?string $value) {
    config(['site.basic_auth' => $value]);

    $this->get('/api/hello')->assertOk();
})->with(['未設定' => null, '空文字' => '']);

it('TC-853-02: 設定があれば、資格情報が無い・違うときは、どの入り口でも 401 を返す', function (string $path) {
    config(['site.basic_auth' => 'user:pass:word']);

    $this->get($path)
        ->assertUnauthorized()
        ->assertHeader('WWW-Authenticate', 'Basic realm="cocktail-db app"');
    $this->withBasicAuth('user', 'pass')->get($path)->assertUnauthorized();
    $this->withBasicAuth('other', 'pass:word')->get($path)->assertUnauthorized();
})->with(['画面' => '/', 'API' => '/api/hello', '稼働の確かめ' => '/up', '無い URL' => '/api/no-such-path']);

it('TC-853-03: 設定と同じ資格情報なら通す(パスワードに : が入っていてもよい)', function (string $path) {
    config(['site.basic_auth' => 'user:pass:word']);

    $this->withBasicAuth('user', 'pass:word')->get($path)->assertOk();
})->with(['API' => '/api/hello', '稼働の確かめ' => '/up']);
