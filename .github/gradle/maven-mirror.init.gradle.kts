import org.gradle.api.artifacts.dsl.RepositoryHandler
import org.gradle.api.artifacts.repositories.MavenArtifactRepository
import org.gradle.api.initialization.resolve.RepositoriesMode

val mavenCentralMirrorUrl = "https://maven-central.storage-download.googleapis.com/maven2/"
val mavenCentralMirrorNormalized = mavenCentralMirrorUrl.trimEnd('/')
val mavenCentralOriginUrls = setOf(
    "https://repo.maven.apache.org/maven2",
    "http://repo.maven.apache.org/maven2",
    "https://repo1.maven.org/maven2",
    "http://repo1.maven.org/maven2",
)

fun RepositoryHandler.configureMavenCentralMirror(prependMirror: Boolean = true) {
    withType<MavenArtifactRepository>().all {
        val normalized = url.toString().trimEnd('/')
        if (normalized in mavenCentralOriginUrls) {
            setUrl(mavenCentralMirrorUrl)
        }
    }

    if (!prependMirror) {
        return
    }

    val existingMirror = filterIsInstance<MavenArtifactRepository>().firstOrNull {
        it.url.toString().trimEnd('/') == mavenCentralMirrorNormalized
    }

    if (existingMirror != null) {
        val portalIndex = indexOfFirst { repo ->
            repo.name.contains("Gradle Central Plugin Repository", ignoreCase = true) ||
                (repo is MavenArtifactRepository && repo.url.toString().contains("plugins.gradle.org"))
        }
        val mirrorIndex = indexOf(existingMirror)
        if (portalIndex in 0 until mirrorIndex) {
            remove(existingMirror)
            add(portalIndex, existingMirror)
        }
    } else {
        val mirrorRepo = maven {
            name = "MavenCentralGoogleMirror"
            url = uri(mavenCentralMirrorUrl)
        }
        if (size > 1 && last() === mirrorRepo) {
            removeAt(size - 1)
            add(0, mirrorRepo)
        }
    }
}

var disallowProjectRepositories = false

beforeSettings {
    pluginManagement.repositories.apply {
        configureMavenCentralMirror(prependMirror = true)
        google()
        gradlePluginPortal()
    }
    dependencyResolutionManagement.repositories.configureMavenCentralMirror(prependMirror = false)
}

settingsEvaluated {
    pluginManagement.repositories.configureMavenCentralMirror(prependMirror = true)

    val mode = dependencyResolutionManagement.repositoriesMode.orNull
    disallowProjectRepositories =
        mode == RepositoriesMode.FAIL_ON_PROJECT_REPOS ||
            mode == RepositoriesMode.PREFER_SETTINGS

    if (dependencyResolutionManagement.repositories.isNotEmpty() || disallowProjectRepositories) {
        dependencyResolutionManagement.repositories.configureMavenCentralMirror(prependMirror = true)
    }
}

allprojects {
    buildscript.repositories.configureMavenCentralMirror(prependMirror = true)
    repositories.configureMavenCentralMirror(prependMirror = !disallowProjectRepositories)

    afterEvaluate {
        buildscript.repositories.configureMavenCentralMirror(prependMirror = true)
        repositories.configureMavenCentralMirror(prependMirror = !disallowProjectRepositories)
    }
}

