# New API 単体の運用と確認

`k8s/` で実行する。`prod` は main へのマージ後に Helmfile CD が適用する。
`dev` の既存 kind 環境でも `./scripts/create-kind-cluster.sh` を再実行して
`volumes/new-api` を作ってから通常の dev apply を行う。

## 管理画面の有効化

`openssl passwd -6` を手元で対話実行し、初期設定専用の長いランダムなパスワードを
入力する。`helm secrets edit secrets/prod-secrets.yaml` でトップレベルに次を追加する。
値は出力の `$6$` から始まるハッシュ 1 行で置き換え、暗号化された変更だけをコミットする。

```yaml
newApi:
  setupPasswordHash: '<openssl passwd -6 の出力>'
```

未設定なら Service・Ingress・管理用プロキシを作らず、Pod 内のループバック待受のみになる。
公開を続ける間は初期設定後も項目を残す。dev で有効化する場合だけ `dev-secrets.yaml` に
別のハッシュを設定し、`https://new-api.localhost` を使用する（信頼できる TLS と 443 番への転送が必要）。

管理画面へのアクセスは信頼できる利用者に限定する。前段の NGINX は TCP 転送時に
`proxy_protocol off` としているため、Traefik にもブラウザの IP は届かない。
同じ Traefik Pod を経由する全利用者が、ログインやセッション更新を含む IP ごとのレート制限枠を共有する。

管理用 NGINX はプライベート IP からの接続でも受信した転送ヘッダーを信用せず、
直接の接続元 IP だけを New API に伝える。管理画面の有効時、New API は `127.0.0.1` だけを
プロキシとして信頼する。起動・準備確認プローブは `127.0.0.1` から本体に直接接続するため、
Traefik などの接続元とは別の枠を使う。

## 初期設定

1. `kubectl -n new-api rollout status deployment/new-api` の成功と HTTPS 証明書を確認し、
   [初期設定](https://new-api.home.ichi-h.com/setup) を直接開く。ブラウザの Basic 認証は
   ユーザー `setup` と上で入力したパスワード（ハッシュではない）。新規導入で既に設定済みなら
   キーを登録せず調査する。プロキシを経由しない `pods/portforward`・exec・Pod 作成権限は運用者に限定する。
2. 管理者名（半角英数字 12 文字以内を推奨）と **初期設定用とは別の** 強いパスワードを設定する。
   デモモードは使用せず、ログイン後に新規ユーザー登録を無効にする。
   以降は [管理画面](https://new-api.home.ichi-h.com/) に New API のアカウントでログインする。
   管理者パスワードはハッシュで SQLite に保存され、SOPS への追加は不要。
   単一 Pod・Redis なしのため `SESSION_SECRET` と `CRYPTO_SECRET` は固定しない。
   再起動時に管理画面の認証が切れたら再ログインする。
3. Channels で OpenRouter を選ぶ。接続先は既定の `https://openrouter.ai/api`、
   キーは OpenRouter 側で利用上限を設定したものを画面で登録する。
   Chat Completions に対応するモデルを有効にし、グループ、モデルの料金設定、
   ユーザーの残高を確認する。チャネルテストや推論には料金が発生し得る。
4. 同じグループで、期限・利用枠を絞った **New API の API キー** を発行する。
   モデル制限を有効にしてテスト用の 1 モデルだけを許可する。
   管理用アクセストークンや上流キーをクライアントに渡さない。

## 受け入れ確認

管理画面だけを Traefik で公開する。`/api/setup` の GET は通常の画面起動にも必要だが、
POST は同一 Origin と Basic 認証の両方を要求する。新規登録、`/v1`、`/v1beta`、
Playground の推論 (`/pg`) はプロキシ経由で使用できない。チャネルテストは管理画面から実行できる。

```sh
# TLS・初期設定の保護と推論経路の非公開を、認証情報なしで確認する
bash releases/new-api/tests/console.sh

# 以下の内部キーの推論テスト時のみ、管理者端末で一時転送する
kubectl -n new-api port-forward --address 127.0.0.1 deployment/new-api 13000:3000
```

別ターミナルで、引数を実際の許可モデル ID と制限外の別モデル ID に置き換える。
キーはプロンプトで入力する。転送先のポートを他のプロセスが使っていないことを確認する。

```sh
bash releases/new-api/tests/smoke.sh 'ALLOWED_MODEL' 'BLOCKED_MODEL'
```

- キーなしの推論は 401、許可外モデルは 403、内部キーでの管理 API 読み取りは
  401/403 を期待する。最後の推論は 200 と空でないテキスト応答を検査する。
  管理画面の利用履歴で OpenRouter 経由であることも確認する。
- 利用のない時間に `kubectl -n new-api rollout restart deployment/new-api` を実行する。
  上記の rollout status と port-forward をやり直し、設定が残り、**同じ内部キー**で
  全項目が通ることを確認する。再びセットアップが表示されたら PVC を確認し、初期化しない。
  終了後はテストキーを失効させ、転送を止める。
- New API 本体は Pod 内の 127.0.0.1:3000 のみで待ち受ける。Traefik は同じ Pod の NGINX :8080 に転送する。
  NetworkPolicy 対応環境でも外向き TCP 443 は OpenRouter のドメイン限定ではない。
  Flannel 単体ではポリシーによる制限を前提にできない。
- `/data` は dev ではローカル、prod では Ceph RBD。DB とバックアップは上流キーや
  内部キーを含む機密情報として扱う。PVC の保持はバックアップではなく、既存の
  Velero 定期バックアップの対象外。削除・更新前に書き込みを止めて別途保全する。

ChatGPT Plus は別検証。採用版の Codex チャネルは OAuth JSON の手動登録を想定し、
画面からの ChatGPT ログインは前提にしない。利用条件と接続方法を確認できた場合のみ、
OpenRouter と別グループ・専用キーで初回推論、認証更新後の再推論、再起動後の再利用を確認する。
`pi` や Hermes の接続先は変更しない。
