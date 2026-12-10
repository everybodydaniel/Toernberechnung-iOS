# TideNode

Willkommen bei der TideNode iOS App Dokumentation.

## Overview

Dies ist die offizielle Dokumentation für TideNode. Sie enthält Beschreibungen für alle Module und Architekturen.

Nauti verwendet auf unterstützten Geräten ab iOS 26 mit aktivierter Apple Intelligence Apple Foundation
Models vollständig lokal. Freie Gespräche, allgemeine Fragen und kreative Textaufgaben erhalten einen
allgemeinen Dialog-Prompt; nautische Beratung verwendet eigene Fachanweisungen. Chat-Eingaben werden
nicht an einen KI-Server übertragen. Vor dem Senden wird die Modellverfügbarkeit erneut geprüft und
bei Nichtverfügbarkeit der konkrete Grund angezeigt.

Der Gesprächskontext wird passend zum verfügbaren Modellbudget verwaltet. Ältere vollständige
Gesprächsrunden können dabei entfallen; die aktuelle Frage wird nicht still gekürzt. Törnplanung,
Navigation und Sicherheitsstatus bleiben durch typisierte App-Aktionen und die deterministische
TideNode-Berechnungslogik kontrolliert. Bildgenerierung ist in diesem Ausbau nicht enthalten.
