/**
 * 可颂音乐插件 TypeScript 类型声明（草案 v1）
 *
 * 这些类型只用于开发时提示，编译/打包时请用 esbuild 等工具擦除类型，
 * 不要把 `import` 留在运行时入口脚本里（QuickJS 入口必须是单文件 CommonJS）。
 *
 * 用法：
 *   import type { PluginHost, Song, CommentPage } from '../plugin-dev/sdk';
 *   export function activate(host: PluginHost) { ... }
 * 再用 esbuild 打包为 CJS，入口导出 `module.exports.activate`。
 */

export type JsonValue =
  | null
  | boolean
  | number
  | string
  | JsonValue[]
  | { [key: string]: JsonValue };

export type JsonObject = { [key: string]: JsonValue };

export type ByteInput =
  | Uint8Array
  | ArrayBuffer
  | string
  | { hex: string }
  | { base64: string };

// ---------------------------------------------------------------------------
// 清单 manifest
// ---------------------------------------------------------------------------

export type PluginPermission = 'net' | 'storage' | 'secrets' | 'ui.web';

export type SourceCapability =
  | 'search@1'
  | 'songs@1'
  | 'playback.audio@1'
  | 'lyrics@1'
  | 'comments@1'
  | 'auth@1'
  | 'library@1'
  | 'recommendations@1'
  | 'mutations@1';

export type HostCapability = 'playback.effects@1';

export interface PluginSourceDecl {
  id: string;
  name: string;
  shortName?: string;
  color?: string;
  requires: SourceCapability[];
  enableNotice?: string;
}

export interface PluginManifest {
  plugin: 1;
  id: string;
  name: string;
  version: string;
  host?: string;
  main?: string;
  author?: string;
  description?: string;
  homepage?: string;
  repository?: string;
  bugs?: string;
  updateURL?: string;
  locales?: string;
  permissions?: PluginPermission[];
  hosts?: string[];
  secrets?: string[];
  capabilities?: HostCapability[];
  effects?: { data: string };
  kind?: 'plugin';
  sources?: PluginSourceDecl[];
}

// ---------------------------------------------------------------------------
// 通用 DTO
// ---------------------------------------------------------------------------

export interface SongArtist {
  name: string;
}

export interface Song {
  id: string;
  title: string;
  artists?: Array<SongArtist | string> | string[];
  artist?: string;
  album?: { name: string } | string;
  durationMs?: number;
  coverUrl?: string;
  quality?: string;
  vip?: boolean;
  /** 插件私有数据，UTF-8 ≤16 KB，必须可 JSON 序列化 */
  data?: JsonObject;
  /** 仅纯音源解析器的外来歌曲、账号写入等场景由宿主附带 */
  source?: string;
  /** 仅 selfCrossSearch 纯音源可能附带，最多 3 条 */
  candidates?: Song[];
}

export interface SongPage {
  items: Song[];
  total?: number;
  hasMore?: boolean;
}

export interface Playlist {
  id: string;
  name: string;
  coverUrl?: string;
  /** 推荐歌单 / 公开歌单展示的作者或推荐语 */
  creator?: string;
  trackCount?: number;
  playCount?: number;
  description?: string;
  /** 插件私有数据，UTF-8 ≤16 KB；推荐歌单读曲目时由宿主原样回传 */
  data?: JsonObject;
  /** 账号歌单：缺省 true */
  isOwn?: boolean;
  /** 账号歌单：true 表示「我喜欢」歌单 */
  isLiked?: boolean;
}

export interface PlaylistSearchPage {
  items: Playlist[];
  total?: number;
  hasMore?: boolean;
}

// ---------------------------------------------------------------------------
// 能力：search@1 / songs@1 / playback.audio@1 / lyrics@1
// ---------------------------------------------------------------------------

export interface SearchCapability {
  searchSongs(keyword: string, page: number, pageSize: number): Promise<SongPage>;
  searchPlaylists?(keyword: string, page: number, pageSize: number): Promise<PlaylistSearchPage>;
  getPlaylistTracks?(playlist: Playlist, page: number, pageSize: number): Promise<SongPage>;
}

export interface SongsCapability {
  getSongs(ids: string[]): Promise<Song[]>;
}

export type AudioQualityPreference = 'lossless' | 'high' | 'standard';
export type AudioQualityName = 'standard' | 'high' | 'lossless';

export interface AudioSourceDto {
  url: string;
  format?: string;
  bitrate?: number;
  headers?: Record<string, string>;
  quality?: string;
  partial?: boolean;
  /** 同一解析结果的备用音频直链，主地址拉流失败时宿主优先切到这些地址重试 */
  backupUrls?: string[];
  bitrateVerified?: boolean;
}

export interface PlaybackAudioCapability {
  /** 注册时读取的常量 */
  qualities?: AudioQualityName[];
  /** 注册时读取的常量，毫秒；默认 30000，最大 60000 */
  timeoutMs?: number;
  /** 仅纯音源解析器 */
  foreignSongs?: boolean;
  /** 仅纯音源解析器；省略表示接受所有来源 */
  foreignSources?: string[];
  dynamicQuality?: boolean;
  selfCrossSearch?: boolean;
  getAudioSource(song: Song, preference: AudioQualityPreference): Promise<AudioSourceDto>;
}

export interface LyricObject {
  raw?: string;
  lyric?: string;
  lrc?: string;
  format?: 'lrc' | 'krc' | string;
  isKrc?: boolean;
}

export interface LyricsCapability {
  getLyrics(song: Song): Promise<string | LyricObject | null>;
}

// ---------------------------------------------------------------------------
// 能力：comments@1
// ---------------------------------------------------------------------------

export type CommentSort = 'hot' | 'latest';

export interface CommentUser {
  id?: string;
  nickname?: string;
  avatarUrl?: string;
}

export interface CommentReplyTo {
  commentId?: string;
  nickname?: string;
  content?: string;
}

export interface Comment {
  id: string;
  content: string;
  user?: CommentUser;
  createdAtMs?: number;
  likedCount?: number;
  liked?: boolean;
  replyCount?: number;
  replyTo?: CommentReplyTo;
  canDelete?: boolean;
}

export interface CommentPage {
  items: Comment[];
  nextCursor?: string;
  hasMore?: boolean;
  total?: number;
}

export interface CommentMutationResult {
  comment?: Comment | null;
}

export interface CommentLikeResult {
  liked?: boolean;
  likedCount?: number;
}

export interface CommentsCapability {
  getComments(
    song: Song,
    sort: CommentSort,
    cursor: string,
    limit: number,
  ): Promise<CommentPage>;
  getReplies?(
    song: Song,
    commentId: string,
    cursor: string,
    limit: number,
  ): Promise<CommentPage>;
  postComment?(song: Song, content: string): Promise<CommentMutationResult | null>;
  postReply?(
    song: Song,
    commentId: string,
    content: string,
  ): Promise<CommentMutationResult | null>;
  deleteComment?(song: Song, commentId: string): Promise<{ deleted: true }>;
  likeComment?(song: Song, commentId: string, liked: boolean): Promise<CommentLikeResult>;
}

// ---------------------------------------------------------------------------
// 能力：auth@1 / library@1 / recommendations@1 / mutations@1
// ---------------------------------------------------------------------------

export interface AuthSession {
  userId: string;
  nickname?: string;
  avatarUrl?: string;
  vipType?: string;
  membershipLabel?: string;
  isMember?: boolean;
  expireAtMs?: number;
  credentials?: JsonValue;
}

export interface LoginMethod {
  id: string;
  kind: 'qr' | 'sms' | 'web';
  label?: string;
}

export interface QrTicket {
  qrId: string;
  imageUrl?: string;
  imageDataUrl?: string;
  qrText?: string;
  qrPayload?: string;
  message?: string;
  pollIntervalMs?: number;
  expiresInMs?: number;
}

export type QrPollStatus = 'pending' | 'scanned' | 'confirmed' | 'expired' | 'cancelled';

export interface QrPollResult extends Partial<AuthSession> {
  status: QrPollStatus;
  message?: string;
  session?: AuthSession;
}

export interface SmsSendResult {
  retryAfterMs?: number;
  captchaUrl?: string;
}

export interface SmsLoginResult extends Partial<AuthSession> {
  webLoginRequired?: boolean;
  message?: string;
  selectionRequired?: boolean;
  accounts?: Array<{
    userId: string;
    nickname?: string;
    avatarUrl?: string;
    level?: number;
  }>;
}

export interface WebSessionOptions {
  url: string;
  title?: string;
  userAgent?: string;
  finish?: {
    cookie?: string;
    urlPrefix?: string;
    button?: string;
  };
  timeoutMs?: number;
}

export interface WebSessionResult {
  url: string;
  cookies: Record<string, string>;
}

export interface AuthCapability {
  getLoginMethods?(): LoginMethod[];
  createQrLogin?(methodId?: string): Promise<QrTicket>;
  pollQrLogin?(methodId: string, qrId: string): Promise<QrPollResult>;
  sendSmsCode?(phone: string, methodId?: string): Promise<SmsSendResult | number>;
  smsLogin?(
    phone: string,
    code: string,
    selectedUserId?: string,
  ): Promise<AuthSession & SmsLoginResult>;
  webLogin?(methodId?: string): Promise<AuthSession>;
  restoreSession?(credentials: JsonValue): Promise<AuthSession | null>;
  refreshSession?(credentials: JsonValue): Promise<AuthSession | null>;
  logout?(credentials: JsonValue): Promise<void>;
  cancelLogin?(methodId?: string): Promise<void>;
}

export interface LibraryCapability {
  getUserPlaylists(): Promise<Array<Playlist & { isLiked?: boolean; isOwn?: boolean }>>;
  getPlaylistTracks(playlistId: string, page: number, pageSize: number): Promise<SongPage>;
  getLikedSongs?(page: number, pageSize: number): Promise<SongPage>;
}

export interface FmChannel {
  id: string;
  name: string;
  hint?: string;
  personal?: boolean;
}

export interface FmOption {
  id: string;
  name: string;
  hint?: string;
}

export interface RecommendationEntry {
  id: string;
  title: string;
  subtitle?: string;
  icon?: string;
  data?: JsonValue;
}

export interface RecommendationsCapability {
  getDailySongs(): Promise<Song[]>;
  getFmChannels(): Promise<FmChannel[]>;
  getFmTracks(channelId: string, optionId?: string): Promise<SongPage>;
  getRecommendationEntries?(): Promise<RecommendationEntry[]>;
  /**
   * 可选；返回当前账号的个性化推荐歌单（公开歌单 DTO）。
   * 宿主在发现页「账号歌单」下方展示横向区块，点卡片时把该歌单 DTO 原样
   * 交给本来源 `search@1.getPlaylistTracks(playlist, page, pageSize)` 读取曲目，
   * 因此返回的 `id` 必须能被自己的 `getPlaylistTracks` 打开，平台私有参数放 `data`。
   */
  getRecommendedPlaylists?(): Promise<Playlist[]>;
  getFmOptions?(channelId: string): Promise<FmOption[]>;
  reportFmFeedback?(song: Song, report: JsonValue): Promise<void>;
}

export interface MutationResult {
  added?: boolean;
  changed?: boolean;
  song?: Song;
}

export interface MutationsCapability {
  likeSong?(song: Song, liked: boolean): Promise<MutationResult | void>;
  addSongToPlaylist?(playlistId: string, song: Song): Promise<MutationResult | void>;
  removeSongFromPlaylist?(playlistId: string, song: Song): Promise<MutationResult | void>;
  createPlaylist?(name: string): Promise<Playlist | void>;
  deletePlaylist?(playlistId: string): Promise<void>;
}

// ---------------------------------------------------------------------------
// 音效数据文件（只读）
// ---------------------------------------------------------------------------

export interface EffectCurve {
  preampDb: number;
  autoPreamp: boolean;
  bands: number[];
  bassDb: number;
  trebleDb: number;
  stereoWidth: number;
  limiter: boolean;
}

export interface EffectPresetItem {
  name: string;
  curve: EffectCurve;
}

export interface EffectPresetPack {
  pack: string;
  items: EffectPresetItem[];
}

export interface HeadphoneFilter {
  type: 'PK' | 'LSC' | 'HSC';
  fcHz: number;
  gainDb: number;
  q: number;
}

export interface HeadphoneCorrection {
  id?: string;
  name: string;
  brand?: string;
  type?: 'over-ear' | 'in-ear';
  preampDb: number;
  filters: HeadphoneFilter[];
}

export interface EffectsDataFile {
  format: 'kesong.audioEffects.data';
  version: 1;
  presets?: EffectPresetPack[];
  headphoneCorrections?: HeadphoneCorrection[];
}

// ---------------------------------------------------------------------------
// host.*
// ---------------------------------------------------------------------------

export type FetchBody = JsonValue | Uint8Array;

export interface FetchOptions {
  method?: string;
  query?: Record<string, string | number | boolean | Array<string | number | boolean>>;
  headers?: Record<string, string>;
  json?: JsonValue;
  form?: Record<string, string | number | boolean | string[]>;
  body?: FetchBody;
  timeout?: number;
  userAgent?: string;
  redirect?: 'follow' | 'manual' | 'error';
  cookies?: boolean;
}

export interface FetchResponse {
  readonly ok: boolean;
  readonly status: number;
  readonly url: string;
  readonly headers: {
    get(name: string): string | null;
    has(name: string): boolean;
  };
  text(): Promise<string>;
  json(): Promise<JsonValue>;
  bytes(): Promise<Uint8Array>;
}

export interface PluginCookie {
  name: string;
  value: string;
  domain: string;
  path: string;
  expiresAt?: number;
  secure: boolean;
  httpOnly: boolean;
}

export type WebSocketEvent =
  | { type: 'message'; binary: false; data: string }
  | { type: 'message'; binary: true; data: Uint8Array }
  | { type: 'error'; message: string }
  | { type: 'closed'; code?: number; reason?: string };

export interface NetApi {
  fetch(url: string, opts?: FetchOptions): Promise<FetchResponse>;
  cookies: {
    list(): Promise<PluginCookie[]>;
    get(name: string): Promise<string | null>;
    set(
      name: string,
      value: string,
      opts?: { domain?: string; path?: string },
    ): Promise<void>;
    remove(name: string): Promise<boolean>;
    clear(): Promise<void>;
  };
  websocket: {
    open(url: string, opts?: { headers?: Record<string, string>; protocols?: string[] }): Promise<string>;
    send(id: string, data: string | Uint8Array): Promise<void>;
    receive(id: string, timeoutMs?: number): Promise<WebSocketEvent>;
    close(id: string): Promise<boolean>;
  };
}

export type CryptoTargetOutput = 'hex' | 'base64' | 'bytes' | 'utf8';

export interface SymmetricOptions {
  mode?: 'cbc' | 'ecb' | 'ctr' | 'gcm';
  iv?: ByteInput;
  padding?: boolean;
  output?: CryptoTargetOutput;
}

export interface CryptoApi {
  md5(data: ByteInput, output?: CryptoTargetOutput): Promise<string | Uint8Array>;
  sha1(data: ByteInput, output?: CryptoTargetOutput): Promise<string | Uint8Array>;
  sha256(data: ByteInput, output?: CryptoTargetOutput): Promise<string | Uint8Array>;
  sha512(data: ByteInput, output?: CryptoTargetOutput): Promise<string | Uint8Array>;
  hmac(
    algorithm: 'md5' | 'sha1' | 'sha256' | 'sha512',
    key: ByteInput,
    data: ByteInput,
    output?: CryptoTargetOutput,
  ): Promise<string | Uint8Array>;
  aes: {
    encrypt(data: ByteInput, key: ByteInput, opts?: SymmetricOptions): Promise<string | Uint8Array>;
    decrypt(data: ByteInput, key: ByteInput, opts?: SymmetricOptions): Promise<string | Uint8Array>;
  };
  des: {
    encrypt(data: ByteInput, key: ByteInput, opts?: Omit<SymmetricOptions, 'mode'> & { mode?: 'cbc' | 'ecb' }): Promise<string | Uint8Array>;
    decrypt(data: ByteInput, key: ByteInput, opts?: Omit<SymmetricOptions, 'mode'> & { mode?: 'cbc' | 'ecb' }): Promise<string | Uint8Array>;
  };
  rsa: {
    encrypt(
      data: ByteInput,
      keyOrPem: string,
      opts?: { padding?: 'pkcs1' | 'none'; output?: 'hex' | 'base64' },
    ): Promise<string>;
  };
  x25519: {
    publicKey(privateKey: ByteInput): Promise<Uint8Array>;
    sharedSecret(privateKey: ByteInput, peerPublicKey: ByteInput): Promise<Uint8Array>;
  };
  randomBytes(length?: number): Promise<Uint8Array>;
  uuid(): Promise<string>;
}

export interface CodecApi {
  base64: {
    encode(bytes: ByteInput, opts?: { url?: boolean }): Promise<string>;
    decode(text: string): Promise<Uint8Array>;
  };
  hex: {
    encode(bytes: ByteInput): Promise<string>;
    decode(text: string): Promise<Uint8Array>;
  };
  utf8: {
    encode(text: string): Promise<Uint8Array>;
    decode(bytes: ByteInput): Promise<string>;
  };
  zlib: {
    deflate(bytes: ByteInput): Promise<Uint8Array>;
    decompress(bytes: ByteInput): Promise<Uint8Array>;
  };
  gzip: {
    compress(bytes: ByteInput): Promise<Uint8Array>;
    decompress(bytes: ByteInput): Promise<Uint8Array>;
  };
}

export interface StorageApi {
  get<T = unknown>(key: string, defaultValue?: T): T | undefined;
  set(key: string, value: JsonValue): void;
  remove(key: string): void;
  keys(): string[];
}

export interface SecretsApi {
  get(slot: string): Promise<string | null>;
  set(slot: string, value: string): Promise<void>;
  remove(slot: string): Promise<void>;
}

export interface UiApi {
  toast(text: string): void;
  openWebSession(opts: WebSessionOptions): Promise<WebSessionResult>;
  riskVerify(txAppId: string): Promise<{ ticket: string; randstr: string } | null>;
}

export interface LogApi {
  debug(...args: unknown[]): void;
  info(...args: unknown[]): void;
  warn(...args: unknown[]): void;
  error(...args: unknown[]): void;
}

export interface SourceRegistration {
  id: string;
  capabilities: Record<string, object>;
}

export interface SourceHandle {
  id: string;
  changed(): void;
}

export interface SourceApi {
  register(def: SourceRegistration): SourceHandle;
  error(code: string, message: string): Error & { code: string };
}

export interface DeviceInfo {
  platform: 'ios' | 'android';
  osVersion: string;
  appVersion: string;
  language: string;
  deviceId: string;
}

export interface PluginHost {
  sources: SourceApi;
  net: NetApi;
  crypto: CryptoApi;
  codec: CodecApi;
  storage: StorageApi;
  secrets: SecretsApi;
  ui: UiApi;
  log: LogApi;
  device: DeviceInfo;
  version: string;
  plugin: { id: string; version: string };
  i18n: {
    text(key: string, params?: Record<string, string | number>): string;
  };
}

export type DisposeFn = () => void | Promise<void>;

export interface PluginModule {
  activate(host: PluginHost): DisposeFn | void | Promise<DisposeFn | void>;
}
