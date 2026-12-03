import { NavLink, Route, Routes, useLocation } from "react-router-dom";
import {
  BarChart3,
  Bell,
  CarFront,
  CircleGauge,
  FileText,
  Fuel,
  LayoutDashboard,
  Menu,
  Moon,
  ReceiptText,
  Settings,
  Sun,
  UserRound,
  Users,
  Wrench,
  X,
} from "lucide-react";
import { useEffect, useState } from "react";

type Theme = "light" | "dark";

function getInitialTheme(): Theme {
  const savedTheme = window.localStorage.getItem("fleetwise-theme");
  if (savedTheme === "light" || savedTheme === "dark") return savedTheme;
  return window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
}

const navItems = [
  { to: "/", label: "Dashboard", icon: LayoutDashboard },
  { to: "/vehicles", label: "Vehicles", icon: CarFront },
  { to: "/drivers", label: "Drivers", icon: Users },
  { to: "/fuel", label: "Fuel", icon: Fuel },
  { to: "/trips", label: "Trips", icon: CircleGauge },
  { to: "/maintenance", label: "Maintenance", icon: Wrench },
  { to: "/expenses", label: "Expenses", icon: ReceiptText },
  { to: "/documents", label: "Documents", icon: FileText },
  { to: "/reports", label: "Reports", icon: BarChart3 },
];

const modules = [
  { name: "Vehicle register", count: "48", change: "+2 this month", icon: CarFront, tone: "blue" },
  { name: "Active drivers", count: "36", change: "4 on assignment", icon: UserRound, tone: "violet" },
  { name: "Fuel spend", count: "$18,420", change: "This month", icon: Fuel, tone: "amber" },
  { name: "Maintenance", count: "$7,280", change: "7 open jobs", icon: Wrench, tone: "green" },
];

function Sidebar({ open, close }: { open: boolean; close: () => void }) {
  return (
    <aside className={open ? "sidebar open" : "sidebar"} aria-label="Main sidebar">
      <div className="brand">
        <div className="brand-mark"><CarFront size={21} /></div>
        <div className="brand-copy">
          <span>FleetWise</span>
          <small>FLEET MANAGEMENT</small>
        </div>
        <button className="icon-button sidebar-close" onClick={close} aria-label="Close menu"><X size={20} /></button>
      </div>
      <nav aria-label="Workspace">
        <span className="sidebar-section-label">WORKSPACE</span>
        {navItems.map(({ to, label, icon: Icon }) => (
          <NavLink key={to} to={to} end={to === "/"} onClick={close} className={({ isActive }) => isActive ? "nav-link active" : "nav-link"}>
            <span className="nav-icon"><Icon size={18} /></span>
            <span>{label}</span>
          </NavLink>
        ))}
      </nav>
      <div className="sidebar-footer">
        <NavLink to="/settings" onClick={close} className={({ isActive }) => isActive ? "nav-link active" : "nav-link"}>
          <span className="nav-icon"><Settings size={18} /></span>
          <span>Settings</span>
        </NavLink>
      </div>
    </aside>
  );
}

function Dashboard() {
  return (
    <div className="page">
      <div className="page-heading">
        <div>
          <p className="eyebrow">OVERVIEW</p>
          <h1>Good morning, Chitova</h1>
        </div>
        <button className="primary-button"><span>+</span> Add vehicle</button>
      </div>

      <section className="metric-grid">
        {modules.map(({ name, count, change, icon: Icon, tone }) => (
          <article className="metric-card" key={name}>
            <div className={`metric-icon ${tone}`}><Icon size={21} /></div>
            <div>
              <p>{name}</p>
              <strong>{count}</strong>
              <small>{change}</small>
            </div>
          </article>
        ))}
      </section>

      <section className="dashboard-grid">
        <article className="panel fleet-panel">
          <div className="panel-heading">
            <div>
              <p className="eyebrow">FLEET STATUS</p>
              <h2>Vehicle overview</h2>
            </div>
            <button className="text-button">View all</button>
          </div>
          <div className="status-row">
            <div className="status-item"><span className="dot active" /><strong>42</strong><small>Active</small></div>
            <div className="status-item"><span className="dot maintenance" /><strong>4</strong><small>Maintenance</small></div>
            <div className="status-item"><span className="dot inactive" /><strong>2</strong><small>Inactive</small></div>
          </div>
          <div className="status-track">
            <span className="active-bar" /><span className="maintenance-bar" /><span className="inactive-bar" />
          </div>
        </article>

        <article className="panel alerts-panel">
          <div className="panel-heading">
            <div>
              <p className="eyebrow">ATTENTION REQUIRED</p>
              <h2>Alerts</h2>
            </div>
            <span className="alert-count">5</span>
          </div>
          <div className="alert-list">
            <div className="alert-item"><span className="alert-icon red"><Bell size={16} /></span><div><strong>3 licences expiring</strong><small>Within the next 30 days</small></div><b>›</b></div>
            <div className="alert-item"><span className="alert-icon amber"><Wrench size={16} /></span><div><strong>2 services overdue</strong><small>Requires immediate action</small></div><b>›</b></div>
            <div className="alert-item"><span className="alert-icon blue"><FileText size={16} /></span><div><strong>Document renewal</strong><small>5 records need review</small></div><b>›</b></div>
          </div>
        </article>
      </section>
    </div>
  );
}

function Placeholder({ title }: { title: string }) {
  return (
    <div className="page">
      <div className="page-heading"><div><p className="eyebrow">FLEETWISE</p><h1>{title}</h1></div></div>
      <article className="panel placeholder-panel">
        <h2>{title} module</h2>
        <p>This template view is ready for API-backed forms, tables and workflows.</p>
        <button className="primary-button">Create new record</button>
      </article>
    </div>
  );
}

export default function App() {
  const [sidebarOpen, setSidebarOpen] = useState(false);
  const [theme, setTheme] = useState<Theme>(getInitialTheme);
  const location = useLocation();
  const pageTitle = location.pathname === "/settings"
    ? "Settings"
    : navItems.find(({ to }) => to === location.pathname)?.label ?? "Fleet operations";

  useEffect(() => {
    document.documentElement.dataset.theme = theme;
    window.localStorage.setItem("fleetwise-theme", theme);
  }, [theme]);

  return (
    <div className="app-shell">
      {sidebarOpen && <button className="backdrop" onClick={() => setSidebarOpen(false)} aria-label="Close navigation" />}
      <Sidebar open={sidebarOpen} close={() => setSidebarOpen(false)} />
      <main className="main-content">
        <header className="topbar">
          <button className="icon-button menu-button" onClick={() => setSidebarOpen(true)} aria-label="Open menu" aria-expanded={sidebarOpen}><Menu size={21} /></button>
          <div className="topbar-context">
            <span className="context-kicker">FLEETWISE</span>
            <strong>{pageTitle}</strong>
          </div>
          <div className="top-actions">
            <button
              className="icon-button theme-toggle"
              onClick={() => setTheme((current) => current === "light" ? "dark" : "light")}
              aria-label={`Switch to ${theme === "light" ? "dark" : "light"} mode`}
              title={`Switch to ${theme === "light" ? "dark" : "light"} mode`}
            >
              {theme === "light" ? <Moon size={20} /> : <Sun size={20} />}
            </button>
            <button className="icon-button notification-button" aria-label="Notifications"><Bell size={20} /><span className="notification-dot" /></button>
            <div className="profile"><div className="avatar">C</div><div><strong>Chitova</strong><small>Fleet Manager</small></div></div>
          </div>
        </header>
        <Routes>
          <Route path="/" element={<Dashboard />} />
          <Route path="/vehicles" element={<Placeholder title="Vehicles" />} />
          <Route path="/drivers" element={<Placeholder title="Drivers" />} />
          <Route path="/fuel" element={<Placeholder title="Fuel Management" />} />
          <Route path="/trips" element={<Placeholder title="Trips" />} />
          <Route path="/maintenance" element={<Placeholder title="Maintenance" />} />
          <Route path="/expenses" element={<Placeholder title="Expenses" />} />
          <Route path="/documents" element={<Placeholder title="Documents" />} />
          <Route path="/reports" element={<Placeholder title="Reports & Analytics" />} />
          <Route path="/settings" element={<Placeholder title="Settings & Users" />} />
        </Routes>
      </main>
    </div>
  );
}
