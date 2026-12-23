// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
// Copyright (c) 2026 The bare-swift Project Authors.

// One entry per public entry point that takes untrusted input (RFC-0059 D1).
// `seeds` are valid inputs to mutate; `nest` is the opening (and closing)
// token of the format's recursion, if it has one.

import Base32
import Base64
import BasicAuth
import Bearer
import Brotli
import Bytes
import CBOR
import Conditional
import ContentEncoding
import Cookie
import CSV
import Deflate
import DotEnv
import FormURLEncoded
import Gzip
import Hex
import HTTPDate
import HTTPParse
import HTTPRange
import IDNA
import JSON
import JSONPatch
import JSONPath
import JSONPointer
import JSONSchemaLite
import JWTClaims
import LinkHeader
import MIME
import MsgPack
import Multipart
import PublicSuffix
import SemVer
import Time
import TOML
import URI
import UUID
import Varint
import WebSocket
import Zlib

struct Target {
    let name: String
    let seeds: [[UInt8]]
    var nest: (open: [UInt8], close: [UInt8])? = nil
    let run: ([UInt8]) -> Void
}

func s(_ string: String) -> [UInt8] { Array(string.utf8) }
func text(_ bytes: [UInt8]) -> String { String(decoding: bytes, as: UTF8.self) }

let targets: [Target] = [
    Target(name: "base64", seeds: [s("aGVsbG8gd29ybGQ="), s("YQ")]) { _ = try? Base64.decode(text($0)) },
    Target(name: "base32", seeds: [s("NBSWY3DP"), s("MZXW6YQ=")]) { _ = try? Base32.decode(text($0)) },
    Target(name: "hex", seeds: [s("deadBEEF00")]) { _ = try? Hex.decode(text($0)) },
    Target(name: "varint", seeds: [[0xE5, 0x8E, 0x26], [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01]]) {
        _ = try? Varint.decode($0)
        _ = try? Varint.decodeSignedLEB128($0)
    },
    Target(name: "cbor", seeds: [[0xA2, 0x61, 0x61, 0x01, 0x61, 0x62, 0x82, 0x02, 0x03], [0x9B, 0, 0, 0, 0, 0, 0, 0, 1, 0xC2, 0x41, 0x01]],
           nest: ([0x81], [0x00])) { _ = try? CBOR.decode(Bytes($0)) },
    Target(name: "msgpack", seeds: [[0x82, 0xA1, 0x61, 0x01, 0xA1, 0x62, 0x92, 0x02, 0x03], [0xDD, 0, 0, 0, 1, 0xC0]],
           nest: ([0x91], [0xC0])) { _ = try? MsgPack.decode(Bytes($0)) },
    Target(name: "json", seeds: [s(#"{"a":[1,2.5e10,"x\u00e9",true,null],"b":{"c":-0.0}}"#)], nest: (s("["), s("]"))) {
        _ = try? JSON.parse(text($0))
    },
    Target(name: "toml", seeds: [s("a = 1\n[b]\nc = \"x\"\nd = [1, 2]\ne = { f = 1979-05-27T07:32:00Z }\n[[g]]\nh = 'i'\n")],
           nest: (s("a = ["), s("]"))) { _ = try? TOML.parse(text($0)) },
    Target(name: "toml-inline", seeds: [s("a = {b = {c = 1}}\n")], nest: (s("a = {b = "), s("}"))) { _ = try? TOML.parse(text($0)) },
    Target(name: "csv", seeds: [s("a,b,c\n1,\"x,\"\"y\",3\n4,5,6\n")]) {
        var reader = CSVReader($0)
        _ = try? reader.headers()
        var n = 0
        while n < 1_000_000, let record = try? reader.readRecord() { _ = record; n += 1 }
    },
    Target(name: "jsonpath", seeds: [s("$.a[?(@.b > 1 && !(@.c == 'x'))].d[0:2]"), s("$..x[*]")], nest: (s("$[?("), s(")]"))) {
        _ = try? JSONPath.parse(text($0))
    },
    Target(name: "jsonpointer", seeds: [s("/a/b~1c/0/~0")]) { _ = try? JSONPointer(text($0)) },
    Target(name: "jsonpatch", seeds: [s(#"[{"op":"add","path":"/a","value":1},{"op":"move","from":"/a","path":"/b"}]"#)], nest: (s("["), s("]"))) {
        _ = try? JSONPatch.parse(text($0))
    },
    Target(name: "jsonschema-lite", seeds: [s(#"{"type":"object","properties":{"a":{"type":"array","items":{"type":"string"}}},"required":["a"]}"#)],
           nest: (s(#"{"items":"#), s("}"))) {
        if let schema = try? JSONSchema(text($0)), let instance = try? JSON.parse(#"{"a":["x",1]}"#) {
            _ = schema.validate(instance)
        }
    },
    Target(name: "cookie", seeds: [s("a=b; c=\"d\"; e=f")]) { _ = try? Cookie.parseCookieHeader(text($0)) },
    Target(name: "set-cookie", seeds: [s("id=a3fWa; Expires=Wed, 21 Oct 2015 07:28:00 GMT; Secure; HttpOnly; Path=/; SameSite=Lax")]) {
        _ = try? Cookie.parseSetCookie(text($0))
    },
    Target(name: "mime", seeds: [s("text/html; charset=\"utf-8\"; q=0.9")]) { _ = try? MIMEType.parse(text($0)) },
    Target(name: "multipart", seeds: [s("--xyz\r\nContent-Disposition: form-data; name=\"a\"\r\n\r\nhello\r\n--xyz--\r\n")]) {
        _ = try? Multipart.parse(Bytes($0), boundary: "xyz")
    },
    Target(name: "link-header", seeds: [s("<https://a.example/?p=2>; rel=\"next\"; title*=UTF-8''x, </b>; rel=prev")]) {
        _ = try? LinkHeader.parse(text($0))
    },
    Target(name: "range", seeds: [s("bytes=0-499, 500-, -200")]) { _ = try? HTTPRange.parseRequest(text($0)) },
    Target(name: "content-range", seeds: [s("bytes 21010-47021/47022")]) { _ = try? HTTPRange.parseContentRange(text($0)) },
    Target(name: "etag-list", seeds: [s("\"a\", W/\"b\", *")]) { _ = try? Conditional.parseETagList(text($0)) },
    Target(name: "basic-auth", seeds: [s("Basic QWxhZGRpbjpvcGVuIHNlc2FtZQ==")]) { _ = try? BasicAuth.parse(text($0)) },
    Target(name: "bearer", seeds: [s("Bearer realm=\"example\", error=\"invalid_token\", error_description=\"x\"")]) {
        _ = try? Bearer.parseWWWAuthenticate(text($0))
        _ = try? Bearer.parseAuthorization(text($0))
    },
    Target(name: "httpdate", seeds: [s("Sun, 06 Nov 1994 08:49:37 GMT"), s("Sunday, 06-Nov-94 08:49:37 GMT")]) { _ = try? HTTPDate(text($0)) },
    Target(name: "httparse", seeds: [s("GET /a?b HTTP/1.1\r\nHost: x\r\nContent-Length: 5\r\n\r\n"), s("HTTP/1.1 200 OK\r\nA: b\r\n\r\n")]) {
        let parser = HTTPParser()
        _ = try? parser.parseRequest($0)
        _ = try? parser.parseResponse($0)
        _ = try? HTTPParser.parseChunkSize($0[...])
    },
    Target(name: "uri", seeds: [s("https://user:pw@例え.テスト:8080/a/../b?c=d#e"), s("http://[::1]/"), s("http://0x7f.1/")]) {
        _ = try? URI.parse(text($0))
    },
    Target(name: "idna", seeds: [s("Bücher.example"), s("xn--bcher-kva.xn--4dbc")]) {
        _ = try? IDNA.toASCII(text($0), options: .strict)
        _ = try? IDNA.toUnicode(text($0))
    },
    Target(name: "publicsuffix", seeds: [s("www.example.co.uk"), s("a.b.xn--85x722f.xn--55qx5d.cn")]) {
        _ = PublicSuffix.registrableDomain(of: text($0))
    },
    Target(name: "dotenv", seeds: [s("A=1\nexport B=\"x ${A} \\n\"\nC='y'\n# c\nD=${B:-z}\n")]) { _ = try? DotEnv.parse(text($0)) },
    Target(name: "semver", seeds: [s(">=1.2.3-alpha.1+b, <2.0.0"), s("1.0.0-rc.1+build.5")]) {
        _ = try? VersionReq.parse(text($0))
        _ = try? Version.parse(text($0))
    },
    Target(name: "form-urlencoded", seeds: [s("a=1&b=%20x+y&c&=d")]) { _ = FormURLEncoded.parse($0) },
    Target(name: "jwt-claims", seeds: [s(#"{"iss":"a","exp":1700000000,"aud":["x","y"],"nbf":1.5}"#)], nest: (s(#"{"x":"#), s("}"))) {
        _ = try? JWTClaims.parse($0)
    },
    Target(name: "time-rfc3339", seeds: [s("1985-04-12T23:20:50.52Z"), s("1990-12-31T15:59:60-08:00")]) {
        _ = try? RFC3339.parse(text($0))
        _ = try? RFC1123.parse(text($0))
    },
    Target(name: "time-iso8601", seeds: [s("2026-W52-3T10:00:00.123456789+05:30"), s("P1Y2M3DT4H5M6.5S")]) {
        _ = try? ISO8601.parse(text($0))
        _ = try? ISO8601Duration.parse(text($0))
        _ = try? HumanDuration.parse(text($0))
    },
    Target(name: "uuid", seeds: [s("f81d4fae-7dec-11d0-a765-00a0c91e6bf6"), s("01ARZ3NDEKTSV4RRFFQ69G5FAV")]) {
        _ = try? UUID(text($0))
        _ = try? ULID(text($0))
    },
    Target(name: "deflate", seeds: [[0xCB, 0x48, 0xCD, 0xC9, 0xC9, 0x07, 0x00]]) { _ = try? Deflate.inflate(Bytes($0)) },
    Target(name: "zlib", seeds: [[0x78, 0x9C, 0xCB, 0x48, 0xCD, 0xC9, 0xC9, 0x07, 0x00, 0x06, 0x2C, 0x02, 0x15]]) {
        _ = try? Zlib.decode(Bytes($0), maxOutput: 1 << 24)
    },
    Target(name: "gzip", seeds: [[0x1F, 0x8B, 0x08, 0x00, 0, 0, 0, 0, 0x00, 0x03, 0xCB, 0x48, 0xCD, 0xC9, 0xC9, 0x07, 0x00, 0x86, 0xA6, 0x10, 0x36, 0x05, 0, 0, 0]]) {
        _ = try? Gzip.decode(Bytes($0), maxOutput: 1 << 24)
    },
    Target(name: "brotli", seeds: [[0x0B, 0x02, 0x80, 0x68, 0x65, 0x6C, 0x6C, 0x6F, 0x03]]) { _ = try? Brotli.decode(Bytes($0), maxOutput: 1 << 24) },
    Target(name: "content-encoding", seeds: [[0x1F, 0x8B, 0x08, 0x00, 0, 0, 0, 0, 0x00, 0x03, 0xCB, 0x48, 0xCD, 0xC9, 0xC9, 0x07, 0x00, 0x86, 0xA6, 0x10, 0x36, 0x05, 0, 0, 0]]) {
        _ = try? ContentEncoding.decode(Bytes($0), contentEncoding: "gzip, identity", maxOutput: 1 << 24)
    },
    Target(name: "websocket-frames", seeds: [[0x81, 0x85, 0x37, 0xFA, 0x21, 0x3D, 0x7F, 0x9F, 0x4D, 0x51, 0x58], [0x82, 0x7F, 0, 0, 0, 0, 0, 0, 0x01, 0x00]]) {
        var codec = FrameCodec()
        codec.feed($0)
        var n = 0
        while n < 100_000, let frame = try? codec.read(maxSize: 1 << 20) { _ = frame; n += 1 }
    },
]
