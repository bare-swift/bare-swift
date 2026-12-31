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
import TLS
import TOML
import URI
import UUID
import Varint
import WebPKI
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

// Server records from RFC 8448: section 3's ServerHello and encrypted
// flight, section 5's HelloRetryRequest, and its second ServerHello flight.
let tlsSeeds: [[UInt8]] = [
    [22,3,3,0,90,2,0,0,86,3,3,166,175,6,164,18,24,96,220,94,110,96,36,156,211,76,149,147,12,138,197,203,20,52,218,193,85,119,46,211,226,105,40,0,19,1,0,0,46,0,51,0,36,0,29,0,32,201,130,136,118,17,32,149,254,102,118,43,219,247,198,114,225,86,214,204,37,59,131,61,241,221,105,177,176,78,117,31,15,0,43,0,2,3,4,23,3,3,2,162,209,255,51,74,86,245,191,246,89,74,7,204,135,181,128,35,63,80,15,69,228,137,231,243,58,243,94,223,120,105,252,244,10,164,10,162,184,234,115,248,72,167,202,7,97,46,249,249,69,203,150,11,64,104,144,81,35,234,120,177,17,180,41,186,145,145,205,5,210,163,137,40,15,82,97,52,170,220,127,199,140,75,114,157,248,40,181,236,247,177,59,217,174,251,14,87,242,113,88,91,142,169,187,53,92,124,121,2,7,22,207,185,177,24,62,243,171,32,227,125,87,166,185,215,71,118,9,174,230,225,34,164,207,81,66,115,37,37,12,125,14,80,146,137,68,76,155,58,100,143,29,113,3,93,46,214,91,14,60,221,12,186,232,191,45,11,34,120,18,203,179,96,152,114,85,204,116,65,16,196,83,186,164,252,214,16,146,141,128,152,16,228,183,237,26,143,217,145,240,106,166,36,130,4,121,126,54,166,167,59,112,162,85,156,9,234,214,134,148,91,162,70,171,102,229,237,216,4,75,76,109,227,252,242,168,148,65,172,102,39,47,216,251,51,14,248,25,5,121,179,104,69,150,201,96,189,89,110,234,82,10,86,168,214,80,245,99,170,210,116,9,150,13,202,99,211,230,136,97,30,165,226,47,68,21,207,149,56,213,26,32,12,39,3,66,114,150,138,38,78,214,84,12,132,131,141,137,247,44,36,70,26,173,109,38,245,158,202,186,154,203,187,49,123,102,217,2,244,242,146,163,106,193,182,57,198,55,206,52,49,23,182,89,98,34,69,49,123,73,238,218,12,98,88,241,0,215,217,97,255,177,56,100,126,146,234,51,15,174,234,109,250,49,199,168,77,195,189,126,27,122,108,113,120,175,54,135,144,24,227,242,82,16,127,36,61,36,61,199,51,157,86,132,200,176,55,139,243,2,68,218,140,135,200,67,245,229,110,180,197,232,40,10,43,72,5,44,249,59,22,73,154,102,219,124,202,113,228,89,148,38,247,212,97,230,111,153,136,43,216,159,197,8,0,190,204,166,45,108,116,17,109,189,41,114,253,161,250,128,248,93,248,129,237,190,90,55,102,137,54,179,53,88,59,89,145,134,220,92,105,24,163,150,250,72,161,129,214,182,250,79,157,98,213,19,175,187,153,47,43,153,47,103,248,175,230,127,118,145,63,163,136,203,86,48,200,202,1,224,198,93,17,198,106,30,42,196,200,89,119,183,199,166,153,155,191,16,220,53,174,105,245,81,86,20,99,108,11,155,104,193,158,210,227,28,11,59,102,118,48,56,235,186,66,243,179,142,220,3,153,243,169,242,63,170,99,151,140,49,127,201,250,102,167,63,96,240,80,77,233,59,91,132,94,39,85,146,193,35,53,238,52,11,188,79,221,213,2,120,64,22,228,179,190,126,240,77,218,73,244,180,64,163,12,181,210,175,147,152,40,253,74,227,121,78,68,249,77,245,166,49,237,228,44,23,25,191,218,191,2,83,254,81,117,190,137,142,117,14,220,83,55,13,43],
    [22,3,3,0,176,2,0,0,172,3,3,207,33,173,116,229,154,97,17,190,29,140,2,30,101,184,145,194,162,17,22,122,187,140,94,7,158,9,226,200,168,51,156,0,19,1,0,0,132,0,51,0,2,0,23,0,44,0,116,0,114,113,220,208,75,184,139,195,24,145,25,57,138,0,0,0,0,238,250,252,118,193,70,184,35,176,150,248,170,202,211,101,221,0,48,149,63,78,223,98,86,54,229,242,27,178,226,63,204,101,75,27,91,64,49,141,16,209,55,171,203,184,117,116,227,110,138,31,2,95,125,250,93,110,80,120,27,94,218,74,161,91,12,139,231,120,37,125,22,170,48,48,233,231,132,29,217,228,192,52,34,103,232,202,12,175,87,31,178,183,207,240,249,52,176,0,43,0,2,3,4],
    [22,3,3,0,176,2,0,0,172,3,3,207,33,173,116,229,154,97,17,190,29,140,2,30,101,184,145,194,162,17,22,122,187,140,94,7,158,9,226,200,168,51,156,0,19,1,0,0,132,0,51,0,2,0,23,0,44,0,116,0,114,113,220,208,75,184,139,195,24,145,25,57,138,0,0,0,0,238,250,252,118,193,70,184,35,176,150,248,170,202,211,101,221,0,48,149,63,78,223,98,86,54,229,242,27,178,226,63,204,101,75,27,91,64,49,141,16,209,55,171,203,184,117,116,227,110,138,31,2,95,125,250,93,110,80,120,27,94,218,74,161,91,12,139,231,120,37,125,22,170,48,48,233,231,132,29,217,228,192,52,34,103,232,202,12,175,87,31,178,183,207,240,249,52,176,0,43,0,2,3,4,22,3,3,0,123,2,0,0,119,3,3,187,52,29,132,127,215,137,196,124,56,113,114,220,12,155,241,71,252,202,203,80,67,216,108,164,197,152,211,255,87,27,152,0,19,1,0,0,79,0,51,0,69,0,23,0,65,4,88,62,5,75,122,102,103,42,224,32,173,157,38,134,252,200,91,90,212,26,19,74,15,3,238,114,184,147,5,43,216,91,76,141,230,119,111,91,4,172,7,216,53,64,234,179,227,217,197,71,188,101,40,196,49,125,41,70,134,9,58,108,173,125,0,43,0,2,3,4,23,3,3,2,150,153,190,226,11,175,91,127,199,39,191,171,98,35,146,138,56,30,109,12,249,196,218,101,63,157,42,123,35,247,222,17,204,232,66,213,207,117,99,23,99,69,15,251,139,12,193,210,56,230,88,175,122,18,173,200,98,67,17,74,177,74,29,162,250,228,38,33,206,72,63,182,36,46,171,250,173,82,86,107,2,179,29,46,221,237,239,235,128,230,106,153,0,213,249,115,180,12,79,223,116,113,158,207,27,104,215,249,195,182,206,185,3,202,19,221,27,184,248,24,122,227,52,23,225,209,82,82,44,88,34,161,160,58,213,44,131,140,85,149,61,97,2,34,135,76,206,142,23,144,178,41,162,170,11,83,200,211,119,238,114,1,130,149,29,198,24,29,197,217,11,209,240,16,94,209,232,74,165,247,89,87,198,102,24,151,7,158,94,165,0,116,73,227,25,123,220,124,155,238,237,221,234,253,216,68,175,165,195,21,236,254,101,229,118,175,233,9,129,40,128,98,14,199,4,139,66,215,245,199,141,118,242,153,214,216,37,52,189,216,245,18,254,188,14,211,129,74,202,71,12,216,0,13,62,28,185,150,43,5,47,187,149,13,246,131,165,44,43,167,126,211,113,59,18,41,55,166,229,23,9,100,226,171,121,105,220,217,128,179,219,155,69,141,167,96,49,36,214,220,0,94,77,110,4,180,208,196,186,243,39,93,184,39,219,186,10,109,176,150,114,23,31,192,87,179,133,29,126,2,104,65,226,151,143,189,35,70,187,239,221,3,118,187,17,8,254,154,204,146,24,159,86,80,170,94,133,216,232,199,182,122,197,16,219,160,3,211,215,225,99,80,187,102,212,80,19,239,212,76,155,96,124,13,49,140,76,125,26,31,92,188,87,226,6,17,128,78,55,135,215,180,164,181,240,142,216,253,112,189,174,173,224,34,96,177,42,184,66,239,105,11,74,62,231,145,30,132,27,55,78,205,94,187,188,42,84,208,71,182,0,51,109,215,208,200,139,75,193,14,88,238,108,182,86,222,114,71,250,32,216,233,29,235,132,98,134,8,207,128,97,91,98,233,108,20,145,199,172,55,85,235,105,1,64,93,52,116,254,26,199,157,16,106,12,238,86,194,87,127,200,132,128,249,108,182,184,198,129,183,182,139,83,193,70,9,57,8,243,80,136,129,117,189,251,11,30,49,173,97,227,11,160,173,254,109,34,58,160,60,7,131,181,0,26,87,88,124,50,138,154,252,252,251,151,141,28,212,50,143,125,157,96,83,14,99,11,239,217,108,12,129,110,226,11,1,0,118,138,226,166,223,81,252,104,241,114,116,10,121,175,17,57,142,227,190,18,82,73,31,169,198,147,71,158,135,127,148,171,124,95,140,173,72,2,3,230,171,123,135,221,113,232,160,114,145,19,223,23,245,238,232,108,225,8,209,215,32,7,236,28,209,60,133,166,193,73,98,30,119,183,215,141,128,90,48,240,190,3,12,49,94,84],
]

let anyServer = ClientConfig(verifier: DangerousAcceptAnyVerifier())

func client() -> ClientConnection {
    try! ClientConnection(config: anyServer, serverName: try! ServerName("server"))
}

let webpkiSeed: [UInt8] = [48, 130, 2, 86, 48, 130, 1, 62, 160, 3, 2, 1, 2, 2, 1, 66, 48, 13, 6, 9, 42, 134, 72, 134, 247, 13, 1, 1, 11, 5, 0, 48, 44, 49, 11, 48, 9, 6, 3, 85, 4, 6, 19, 2, 85, 83, 49, 12, 48, 10, 6, 3, 85, 4, 10, 12, 3, 79, 114, 103, 49, 15, 48, 13, 6, 3, 85, 4, 3, 12, 6, 114, 111, 111, 116, 67, 65, 48, 30, 23, 13, 50, 53, 48, 51, 50, 54, 50, 50, 49, 56, 50, 53, 90, 23, 13, 50, 54, 48, 51, 50, 54, 50, 50, 49, 56, 50, 53, 90, 48, 49, 49, 11, 48, 9, 6, 3, 85, 4, 6, 19, 2, 85, 83, 49, 12, 48, 10, 6, 3, 85, 4, 10, 12, 3, 79, 114, 103, 49, 20, 48, 18, 6, 3, 85, 4, 3, 12, 11, 101, 120, 97, 109, 112, 108, 101, 46, 99, 111, 109, 48, 129, 159, 48, 13, 6, 9, 42, 134, 72, 134, 247, 13, 1, 1, 1, 5, 0, 3, 129, 141, 0, 48, 129, 137, 2, 129, 129, 0, 176, 122, 88, 26, 87, 219, 202, 121, 250, 12, 209, 254, 147, 130, 72, 4, 253, 65, 253, 150, 102, 192, 254, 183, 43, 100, 118, 206, 153, 64, 174, 101, 168, 253, 161, 38, 96, 157, 187, 84, 251, 20, 235, 149, 70, 145, 96, 17, 89, 40, 148, 159, 162, 90, 219, 107, 15, 208, 142, 88, 221, 13, 46, 120, 87, 180, 80, 196, 211, 147, 234, 100, 226, 235, 186, 29, 169, 31, 167, 227, 223, 219, 117, 160, 33, 209, 148, 60, 86, 247, 186, 149, 181, 75, 187, 6, 107, 80, 84, 11, 127, 212, 119, 238, 19, 1, 31, 5, 247, 196, 104, 243, 252, 150, 103, 26, 137, 83, 114, 94, 132, 113, 141, 179, 128, 181, 116, 43, 2, 3, 1, 0, 1, 163, 2, 48, 0, 48, 13, 6, 9, 42, 134, 72, 134, 247, 13, 1, 1, 11, 5, 0, 3, 130, 1, 1, 0, 93, 159, 68, 16, 114, 160, 59, 108, 246, 17, 53, 132, 103, 21, 55, 156, 116, 5, 59, 185, 105, 0, 225, 196, 80, 183, 195, 46, 160, 155, 125, 79, 4, 226, 208, 96, 143, 115, 124, 236, 218, 56, 202, 33, 245, 183, 246, 104, 35, 134, 68, 128, 65, 93, 1, 33, 3, 6, 196, 20, 54, 238, 59, 163, 226, 55, 69, 143, 174, 4, 232, 226, 112, 119, 104, 24, 122, 85, 81, 68, 184, 123, 88, 38, 25, 152, 3, 86, 3, 179, 145, 11, 27, 109, 31, 29, 28, 72, 164, 169, 1, 181, 222, 174, 80, 241, 193, 140, 91, 150, 4, 142, 238, 102, 74, 34, 11, 36, 248, 17, 6, 42, 65, 194, 79, 147, 164, 24, 112, 250, 110, 218, 26, 181, 180, 22, 225, 37, 95, 193, 13, 170, 74, 1, 107, 119, 76, 29, 60, 242, 30, 180, 75, 189, 140, 152, 144, 132, 174, 200, 228, 57, 89, 122, 92, 188, 229, 211, 200, 9, 5, 107, 103, 183, 37, 239, 177, 45, 65, 208, 173, 87, 214, 97, 247, 187, 69, 49, 0, 178, 248, 243, 132, 125, 193, 70, 122, 37, 174, 148, 249, 96, 241, 110, 71, 51, 166, 206, 148, 114, 211, 138, 108, 140, 201, 29, 160, 188, 18, 83, 217, 125, 217, 145, 181, 251, 75, 216, 10, 231, 112, 120, 37, 137, 118, 91, 234, 84, 2, 55, 145, 38, 15, 216, 104, 133, 223, 155, 254, 36, 143, 217, 53, 200, 143, 245]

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
    // The bytes as the server's first flight.
    Target(name: "tls-client-flight", seeds: tlsSeeds) {
        var c = client()
        c.feed($0)
        _ = try? c.process()
        _ = try? c.read()
        var out: [UInt8] = []
        _ = c.write(into: &out)
    },
    // The same bytes one record per call, then end of stream.
    Target(name: "tls-client-chunked", seeds: tlsSeeds) { input in
        var c = client()
        var i = 0
        while i < input.count {
            let n = min(input.count - i, 1 + (i % 7) * 97)
            c.feed(input[i..<(i + n)])
            if (try? c.process()) == nil { return }
            i += n
        }
        _ = try? c.receivedEOF()
    },
    // A certificate from swift-webpki's fixtures, parsed as an end entity
    // and as a trust anchor, then checked for a name and its SCT list.
    Target(name: "webpki-certificate", seeds: [webpkiSeed]) {
        if let ee = try? EndEntityCertificate(der: $0) {
            _ = try? ee.verifyIsValid(for: try! ServerName("example.com"))
            _ = try? ee.sctLogTimestamps()
        }
        _ = try? TrustAnchor(trustedCertificate: $0)
    },
]
