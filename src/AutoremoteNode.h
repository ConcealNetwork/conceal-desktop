// Copyright (c) 2018-2026 Conceal Network & Conceal Devs

// Distributed under the MIT/X11 software license, see the accompanying
// file COPYING or http://www.opensource.org/licenses/mit-license.php.

#pragma once

#include <QByteArray>
#include <QString>

namespace WalletGui
{

  // True when the value is a bare or http host:port with a non-empty host and a port in 1..65535.
  bool isValidNodeAddress(const QString& _address);

  // The node from a pool reply {"success":true,"url":"host:port"}; empty when unusable.
  QString parsePoolRandomUrl(const QByteArray& _body);

  // The pool node when usable, else the saved node when usable, else empty.
  QString chooseAutoremoteNode(const QString& _poolUrl, const QString& _savedNode);

}  // namespace WalletGui
