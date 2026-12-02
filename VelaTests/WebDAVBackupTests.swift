//
//  WebDAVBackupTests.swift
//  VelaTests
//
//  WebDAV 备份: where the file goes, which servers are refused, how the
//  credentials are sent, and that an archive survives the round trip and
//  refuses files that are not Vela backups.
//

import XCTest
@testable import Vela

final class WebDAVBackupTests: XCTestCase {
    func testTheBackupLivesInAVelaFolderUnderTheServerPath() throws {
        let account = WebDAVAccount(serverURL: "https://dav.jianguoyun.com/dav", username: "u")
        XCTAssertEqual(try account.folderURL().absoluteString, "https://dav.jianguoyun.com/dav/Vela/")
        XCTAssertEqual(try account.fileURL().absoluteString, "https://dav.jianguoyun.com/dav/Vela/vela-backup.json")

        let slashed = WebDAVAccount(serverURL: " https://nas.example.com:5006/ ", username: "u")
        XCTAssertEqual(try slashed.folderURL().absoluteString, "https://nas.example.com:5006/Vela/")
    }

    func testCredentialsAndQueriesInTheAddressAreDropped() throws {
        let account = WebDAVAccount(serverURL: "https://me:secret@dav.example.com/remote.php/dav/?x=1#y", username: "u")
        XCTAssertEqual(try account.folderURL().absoluteString, "https://dav.example.com/remote.php/dav/Vela/")
    }

    func testOnlyHTTPSServersAreAccepted() {
        XCTAssertThrowsError(try WebDAVAccount(serverURL: "http://dav.example.com/", username: "u").folderURL()) { error in
            XCTAssertEqual(error as? WebDAVBackupError, .insecureServer)
        }
        XCTAssertThrowsError(try WebDAVAccount(serverURL: "not a url", username: "u").folderURL()) { error in
            XCTAssertEqual(error as? WebDAVBackupError, .invalidServer)
        }
    }

    func testBasicAuthorizationIsEncodedAsUTF8() {
        XCTAssertEqual(
            WebDAVClient.authorizationHeader(username: "user", password: "pa:ss"),
            "Basic dXNlcjpwYTpzcw=="
        )
        XCTAssertEqual(
            WebDAVClient.authorizationHeader(username: "用户", password: "密"),
            "Basic " + Data("用户:密".utf8).base64EncodedString()
        )
    }

    func testAnArchiveSurvivesTheRoundTrip() throws {
        let archive = VelaBackupArchive(
            createdAt: Date(timeIntervalSince1970: 1_800_000_000),
            bookmarksHTML: "<DL><DT><A HREF=\"https://example.com\">例子</A></DL>",
            history: Data("[]".utf8)
        )
        let decoded = try VelaBackupArchive.decode(try archive.encoded())
        XCTAssertEqual(decoded, archive)
    }

    func testOtherFilesAreNotTakenForBackups() throws {
        XCTAssertThrowsError(try VelaBackupArchive.decode(Data("{}".utf8)))

        var foreign = VelaBackupArchive(bookmarksHTML: "", history: Data())
        foreign.format = "something-else"
        XCTAssertThrowsError(try VelaBackupArchive.decode(try foreign.encoded())) { error in
            XCTAssertEqual(error as? WebDAVBackupError, .notABackup)
        }

        var future = VelaBackupArchive(bookmarksHTML: "", history: Data())
        future.version = VelaBackupArchive.currentVersion + 1
        XCTAssertThrowsError(try VelaBackupArchive.decode(try future.encoded())) { error in
            XCTAssertEqual(error as? WebDAVBackupError, .newerVersion)
        }
    }

    func testMissingCredentialsAreReportedBeforeAnyRequest() async {
        let client = WebDAVClient(
            account: WebDAVAccount(serverURL: "https://dav.example.com/", username: ""),
            password: ""
        )
        do {
            try await client.testConnection()
            XCTFail("expected missing credentials")
        } catch {
            XCTAssertEqual(error as? WebDAVBackupError, .missingCredentials)
        }
    }
}
