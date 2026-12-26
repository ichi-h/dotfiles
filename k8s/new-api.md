# New API 単体の運用と確認

`k8s/` で実行する。`prod` は main へのマージ後に Helmfile CD が適用する。
`dev` の既存 kind 環境でも `./scripts/create-kind-cluster.sh` を再実行して
`volumes/new-api` を作ってから通常の dev apply を行う。

## 初期設定

```sh
kubectl -n new-api rollout status deployment/new-api
kubectl -n new-api port-forward --address 127.0.0.1 deployment/new-api 13000:3000
```

1. 信頼できる端末で転送の成功を確認し、`http://127.0.0.1:13000/setup` を開く。
   空の DB では最初に操作した人が管理者になる。`new-api` 名前空間の
   `pods/portforward`、exec、Pod 作成などの権限を運用者に限定する。
   新規導入なのに設定済みなら、キーを登録せず調査する。
2. 管理者名（半角英数字 12 文字以内を推奨）と固有の強いパスワードを設定する。
   デモモードは使用せず、ログイン後に新規ユーザー登録を無効にする。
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
- Pod の待受はループバックのみ。Service と Ingress は作らない。
  NetworkPolicy 対応環境でも外向き TCP 443 は OpenRouter のドメイン限定ではない。
  Flannel 単体ではポリシーによる制限を前提にできない。
- `/data` は dev ではローカル、prod では Ceph RBD。DB とバックアップは上流キーや
  内部キーを含む機密情報として扱う。PVC の保持はバックアップではなく、既存の
  Velero 定期バックアップの対象外。削除・更新前に書き込みを止めて別途保全する。

ChatGPT Plus は別検証。採用版の Codex チャネルは OAuth JSON の手動登録を想定し、
画面からの ChatGPT ログインは前提にしない。利用条件と接続方法を確認できた場合のみ、
OpenRouter と別グループ・専用キーで初回推論、認証更新後の再推論、再起動後の再利用を確認する。
`pi` や Hermes の接続先は変更しない。
