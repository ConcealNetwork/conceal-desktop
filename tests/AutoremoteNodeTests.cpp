// Copyright (c) 2018-2026 Conceal Network & Conceal Devs

// Distributed under the MIT/X11 software license, see the accompanying
// file COPYING or http://www.opensource.org/licenses/mit-license.php.

#include <QtTest>

#include "AutoremoteNode.h"

using namespace WalletGui;

class AutoremoteNodeTests : public QObject
{
  Q_OBJECT

private Q_SLOTS:
  void parsesPoolReply() const
  {
    QCOMPARE(parsePoolRandomUrl("{\"success\":true,\"url\":\"explorer.conceal.network:16000\"}"),
             QString("explorer.conceal.network:16000"));
    QCOMPARE(parsePoolRandomUrl("{\"success\":true,\"url\":\"116.203.223.188:16000\"}"),
             QString("116.203.223.188:16000"));
  }

  void rejectsUnusablePoolReply() const
  {
    QVERIFY(parsePoolRandomUrl("").isEmpty());
    QVERIFY(parsePoolRandomUrl("not json").isEmpty());
    QVERIFY(parsePoolRandomUrl("{\"success\":false,\"url\":\"node.example:16000\"}").isEmpty());
    QVERIFY(parsePoolRandomUrl("{\"success\":true}").isEmpty());
    QVERIFY(parsePoolRandomUrl("{\"success\":true,\"url\":\"\"}").isEmpty());
    QVERIFY(parsePoolRandomUrl("{\"success\":true,\"url\":\"node.example\"}").isEmpty());
    QVERIFY(parsePoolRandomUrl("{\"success\":true,\"url\":\"node.example:0\"}").isEmpty());
    QVERIFY(parsePoolRandomUrl("{\"success\":true,\"url\":\"node.example:70000\"}").isEmpty());
    QVERIFY(
        parsePoolRandomUrl("{\"success\":true,\"url\":\"ftp://node.example:16000\"}").isEmpty());
    QVERIFY(parsePoolRandomUrl("{\"success\":true,\"url\":\"node.example:16000/path\"}").isEmpty());
  }

  void validatesNodeAddress() const
  {
    QVERIFY(isValidNodeAddress("node.example:16000"));
    QVERIFY(isValidNodeAddress("http://node.example:16000"));
    QVERIFY(isValidNodeAddress("83.108.237.88:16000"));
    QVERIFY(!isValidNodeAddress(""));
    QVERIFY(!isValidNodeAddress("node.example"));
    QVERIFY(!isValidNodeAddress(":16000"));
    QVERIFY(!isValidNodeAddress("user@node.example:16000"));
    QVERIFY(!isValidNodeAddress("node.example:16000?x=1"));
  }

  void poolNodeWinsOverSavedLeftover() const
  {
    QCOMPARE(chooseAutoremoteNode("116.203.223.188:16000", "83.108.237.88:16000"),
             QString("116.203.223.188:16000"));
  }

  void savedNodeIsFallbackWhenPoolUnusable() const
  {
    QCOMPARE(chooseAutoremoteNode("", "83.108.237.88:16000"), QString("83.108.237.88:16000"));
  }

  void invalidSavedNodeIsNotUsed() const
  {
    QVERIFY(chooseAutoremoteNode("", "not a node").isEmpty());
  }

  void noUsableNodeGivesEmpty() const { QVERIFY(chooseAutoremoteNode("", "").isEmpty()); }
};

QTEST_GUILESS_MAIN(AutoremoteNodeTests)

#include "AutoremoteNodeTests.moc"
