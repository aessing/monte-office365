@{
    # Unter anderem Namen kopieren. Keine Passwörter oder App-Geheimnisse eintragen.
    # Relative Pfade beziehen sich auf den Ort dieser Konfiguration.
    Ordner       = './Pilot-01'
    Inventar     = './Inventar'
    QuellTeams   = @()    # Vor Export die gewünschten Quell-Team-GUIDs eintragen.
    AlleTeams    = $false # Nur bewusst für den vollständigen Quelltenant aktivieren.
    Auswahl      = @()    # Optional Teilmenge für Plan, Import und Folgeschritte.
    AusgeschlosseneQuellkonten = @() # Bestätigte Quell-IDs für ein privates Standardteam.
    Zielvorgaben = ''     # Optional Pfad zu Ziele.json.
    Quelle = @{
        TenantId        = ''
        ClientId        = ''
        CertificatePath = ''
        NotesClientId   = ''
        NotesAccount    = ''
        TeacherClientId = '' # Optional für die Bewertungsdefinitionen im Quellkurs.
        TeacherAccount  = ''
        TeacherByCourse = $false # Bei mehreren Lehrkräften pro Serie, siehe ANLEITUNG.md.
        CourseTeachers  = @{}    # Optional Quell-Team-ID = UPN im jeweiligen Tenant.
    }
    Ziel = @{
        TenantId        = ''
        ClientId        = ''
        CertificatePath = ''
        NotesClientId   = ''
        NotesAccount    = ''
        TeacherClientId = '' # Für Klassen mit Raster, Kategorien, Abgaben und Noten.
        TeacherAccount  = ''
        TeacherByCourse = $false # Bei mehreren Lehrkräften pro Serie, siehe ANLEITUNG.md.
        CourseTeachers  = @{}    # Optional Quell-Team-ID = UPN im jeweiligen Tenant.
    }
    # Der umfassende Modus benötigt Zertifikate, SharePoint REST und OneNote-Anmeldung.
    PortablePfx       = $false # Optional $true bei fehlendem Schlüsselbund. Siehe TECHNIK.md.
    SharePoint        = $true
    Versionspakete    = $false # Optionaler Pilot für native historische Dateiversionen. Siehe TECHNIK.md.
    Quellvergleich    = $true # Am Ende jedes Team-Exports die Quelle ein zweites Mal lesen.
    EffektiveRechte   = $true # Pro Konto und Berechtigungsbereich in SharePoint prüfen.
    WebsiteRechte     = $true # Eigene SharePoint-Gruppen und Rollen in neu erstellten Teams.
    Metadaten         = $true
    Website           = $true
    Notizbuecher      = $true
    Apps              = @() # Explizit erlaubte Katalog- oder Manifest-IDs.
    WartezeitMinuten  = 20
    NurGruen          = $true # Verify bleibt bei offenen Punkten unvollständig. Finalize wartet auf deren Klärung.
    Farbschema        = 'Auto' # Auto, Dark, Light oder Plain
    # Geprüfte IDs separat aufbewahren. Optional erst im jeweiligen Lauf eingeben.
    ExportId          = ''
    PlanId            = ''
    ReparaturId       = ''
    NotizbuchId       = ''
    ArchivBibliothek  = '' # Optionaler Speicherort auf einer separaten, geschützten Website.
    # Nur für die zweite Serie (geänderter Quellbestand).
    Vorher = @{
        Ordner        = ''
        ExportId      = ''
        PlanId        = ''
        VergleichId   = ''
    }
}
